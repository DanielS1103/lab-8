#!/usr/bin/env python3
"""
Laboratory 8 — Validacion cruzada de los manifiestos.

No sustituye a la validacion de esquema del API server: comprueba las
consistencias SEMANTICAS entre Deployment y Service, que son precisamente las
que fallan EN SILENCIO.

El caso mas traicionero es el selector del Service: si no casa con las
etiquetas de los pods, Kubernetes acepta ambos objetos sin una sola queja, el
Deployment levanta sus 4 replicas tan contento, y el Service simplemente no
tiene endpoints. El sintoma es un 'connection refused' al llamar al NodePort,
sin ningun evento ni error que apunte a la causa.

    python scripts/validate-manifests.py
"""
import pathlib
import sys

try:
    import yaml
except ImportError:
    sys.exit("Falta PyYAML:  pip install pyyaml")

K8S = pathlib.Path(__file__).resolve().parent.parent / "k8s"
errors, warnings = [], []


def load(name):
    with open(K8S / name, encoding="utf-8") as fh:
        return yaml.safe_load(fh)


dep = load("component-deployment.yaml")
svc = load("component-service.yaml")

dep_spec = dep["spec"]
pod_spec = dep_spec["template"]["spec"]
pod_labels = dep_spec["template"]["metadata"]["labels"]
container = pod_spec["containers"][0]
container_port = container["ports"][0]["containerPort"]

# 1. El selector del Deployment debe casar con las etiquetas del pod template.
#    Si no, el API server rechaza el objeto directamente.
sel = dep_spec["selector"]["matchLabels"]
if not all(pod_labels.get(k) == v for k, v in sel.items()):
    errors.append(f"selector del Deployment {sel} no casa con las etiquetas del pod {pod_labels}")

# 2. El selector del Service debe casar con las etiquetas del pod. FALLA EN SILENCIO.
ssel = svc["spec"]["selector"]
if not all(pod_labels.get(k) == v for k, v in ssel.items()):
    errors.append(
        f"selector del Service {ssel} no casa con las etiquetas del pod {pod_labels} "
        "-> el Service se quedaria SIN ENDPOINTS, sin ningun error visible"
    )

# 3. targetPort del Service == containerPort del contenedor.
port = svc["spec"]["ports"][0]
if port["targetPort"] != container_port:
    errors.append(f"targetPort {port['targetPort']} != containerPort {container_port}")

# 4. nodePort dentro del rango por defecto.
np = port.get("nodePort")
if np is not None and not (30000 <= np <= 32767):
    errors.append(f"nodePort {np} fuera del rango 30000-32767")

# 5. Las probes deben apuntar al puerto del contenedor.
for probe in ("readinessProbe", "livenessProbe"):
    p = container.get(probe)
    if p and "httpGet" in p and p["httpGet"]["port"] != container_port:
        errors.append(f"{probe} apunta al puerto {p['httpGet']['port']}, no a {container_port}")

# 6. La anti-afinidad debe seleccionar las etiquetas reales del pod; si no,
#    no hace nada y los pods pueden amontonarse en un nodo sin aviso.
try:
    terms = pod_spec["affinity"]["podAntiAffinity"][
        "preferredDuringSchedulingIgnoredDuringExecution"
    ]
    for t in terms:
        for expr in t["podAffinityTerm"]["labelSelector"]["matchExpressions"]:
            key, vals = expr["key"], expr["values"]
            if pod_labels.get(key) not in vals:
                errors.append(
                    f"la anti-afinidad busca {key} in {vals} pero el pod tiene "
                    f"{key}={pod_labels.get(key)} -> la regla no surtiria efecto"
                )
except KeyError:
    warnings.append("no hay regla de podAntiAffinity: los pods podrian amontonarse en un nodo")

# 7. limits >= requests.
res = container.get("resources", {})
req_mem = res.get("requests", {}).get("memory")
lim_mem = res.get("limits", {}).get("memory")


def mebibytes(v):
    v = str(v)
    for suf, mult in (("Gi", 1024), ("Mi", 1), ("G", 1000), ("M", 1)):
        if v.endswith(suf):
            return float(v[: -len(suf)]) * mult
    return float(v) / (1024 * 1024)


if req_mem and lim_mem and mebibytes(lim_mem) < mebibytes(req_mem):
    errors.append(f"limits.memory ({lim_mem}) < requests.memory ({req_mem})")
if not res.get("requests"):
    warnings.append("sin resources.requests: el scheduler no tiene criterio para repartir")

# 8. Marcador de Docker Hub sin sustituir.
if "DOCKERHUB_USER" in container["image"]:
    warnings.append(
        f"la imagen sigue siendo el marcador '{container['image']}' "
        "-> ejecuta scripts/build-and-push.ps1 -DockerUser <tu-usuario>"
    )

# 9. Replicas vs nodos.
if dep_spec["replicas"] < 2:
    errors.append("replicas < 2: no habria Replication ni Hot Spare que demostrar")

# ---------------------------------------------------------------- informe ----
print(f"Deployment : {dep['metadata']['name']}  ({dep_spec['replicas']} replicas)")
print(f"Service    : {svc['metadata']['name']}  ({svc['spec']['type']})")
print(f"Etiquetas  : {pod_labels}")
print(f"Puertos    : nodePort {np} -> port {port['port']} -> targetPort {port['targetPort']}")
print()

for w in warnings:
    print(f"AVISO  {w}")
for e in errors:
    print(f"ERROR  {e}")

if errors:
    print(f"\n{len(errors)} error(es).")
    sys.exit(1)
print(f"\nManifiestos consistentes.{'' if not warnings else f' ({len(warnings)} aviso/s)'}")
