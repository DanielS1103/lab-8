# -*- coding: utf-8 -*-
"""Vista de Componentes y Conectores — Laboratorio 8."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, legend

W, H = 1900, 940
s = Svg(W, H, "Vista de Componentes y Conectores — el patrón Cluster y sus cuatro sub-patrones")

K = "#111111"      # conector sincrono (peticion)
G = "#555555"      # conector de control / observacion

# ------------------------------- clientes ------------------------------------
s.comp(70, 62, 250, 52, "Cliente externo\nbash loadtest.sh · curl", "pres", size=10)
s.comp(400, 62, 250, 52, "Cliente interno al clúster\n(cualquier otro pod)", "pres", size=10)
s.comp(1240, 62, 180, 52, "kubectl", "pres", size=11)

# --------------------- sub-patrón 1: Service Discovery -----------------------
s.frame(372, 156, 440, 150, "Sub-patrón  ·  SERVICE DISCOVERY", "group", lsize=11.5,
        lanchor="middle", lcolor="#333")
s.comp(390, 198, 170, 66, "CoreDNS\nUDP :53", "logic", size=10.5)
s.comp(630, 190, 172, 84, "Service\ncomponent-service\nClusterIP 10.43.202.159\nport 80 → 8000\nnodePort 30080",
       "orch", size=8.8)

# ----------------- sub-patrón 2: Internal Load Balancing ---------------------
s.frame(70, 348, 690, 160, "Sub-patrón  ·  INTERNAL LOAD BALANCING", "group", lsize=11.5,
        lanchor="middle", lcolor="#333")
s.comp(104, 392, 268, 86, "kube-proxy  ·  iptables\nreglas replicadas en CADA nodo\nstatistic mode random probability",
       "rprox", size=9.4)
s.comp(450, 400, 270, 70, "EndpointSlice\npool de pods con\ncondition Ready", "logic", size=9.6)

# ------------- sub-patrones 3 y 4: Replication + Hot Spare -------------------
s.frame(70, 556, 1350, 186,
        "Sub-patrones  ·  REPLICATION (replicas = 4)  +  HOT SPARE (las cuatro réplicas vivas y sirviendo)",
        "group", lsize=11.5, lanchor="middle", lcolor="#333")
pods = []
for i, (nm, nd) in enumerate([("réplica 1", "machine-a"), ("réplica 2", "machine-a"),
                              ("réplica 3", "machine-b"), ("réplica 4", "cloud-azure")]):
    px = 110 + i * 330
    s.comp(px, 606, 280, 104,
           "pod reliability-component\n%s  ·  %s\n\nFastAPI :8000\nGET /        → hostname + nodo\nGET /healthz → readiness" % (nm, nd),
           "logic", size=9.2)
    pods.append((px, 606, 280, 104))

# ------------------------------ control plane --------------------------------
s.frame(900, 156, 520, 272, "Control plane  ·  machine-a", "node", lsize=11.5, lanchor="middle")
s.comp(928, 192, 464, 44, "kube-apiserver  :6443", "orch", size=11)
s.comp(928, 262, 140, 56, "endpoints\ncontroller", "logic", size=9.8)
s.comp(1080, 262, 140, 56, "ReplicaSet\ncontroller", "logic", size=9.8)
s.comp(928, 334, 140, 56, "node\ncontroller", "logic", size=9.8)
s.comp(1080, 334, 140, 56, "scheduler", "logic", size=9.8)
s.db(1248, 262, 144, 128, "datastore\nSQLite", "dbrel", size=9.6)

s.comp(104, 782, 268, 56, "kubelet  ·  uno por nodo\nejecuta las sondas del pod", "logic", size=9.6)

# ================================ conectores =================================
# 1. cliente externo -> kube-proxy por el NodePort (no pasa por CoreDNS)
s.balljoint(195, 136, "v")
s.arrow([(195, 114), (195, 392)], "HTTP  ·  NodePort :30080\n(se entra por CUALQUIER nodo)",
        color=K, sw=1.6, lsize=9.6, lpos=0.62)

# 2. cliente interno -> CoreDNS -> Service -> kube-proxy
s.balljoint(475, 136, "v")
s.arrow([(475, 114), (475, 198)], "DNS\nUDP :53", color=K, sw=1.6, lsize=9.6)
s.arrow([(560, 231), (630, 231)], "", color=K, sw=1.6)
s.text(595, 218, "resuelve", size=8.8, fill="#333")
s.arrow([(716, 274), (716, 324), (238, 324), (238, 392)],
        "HTTP  ·  ClusterIP 10.43.202.159:80", color=K, sw=1.6, lsize=9.6, lpos=0.55)

# 3. el EndpointSlice define el pool que kube-proxy programa
s.arrow([(450, 435), (372, 435)], "define\nel pool", color=G, sw=1.4, dash="6,3", lsize=9.4)

# 4. kube-proxy -> pods (DNAT aleatorio)
s.balljoint(238, 500, "v")
for p in pods:
    s.arrow([(238, 478), (238, 528), (p[0] + p[2] / 2.0, 528), (p[0] + p[2] / 2.0, 606)],
            "", color=K, sw=1.5)
s.text(262, 516, "DNAT aleatorio  →  :8000", size=9.6, fill=K, anchor="start")

# 5. kubelet ejecuta la sonda y publica el estado
s.arrow([(238, 782), (238, 744)], "", color=G, sw=1.4, dash="6,3")
s.text(248, 764, "GET /healthz cada 5 s  (readinessProbe)", size=9.4, fill=G, anchor="start")
s.arrow([(372, 810), (1480, 810), (1480, 214), (1392, 214)],
        "publica la condición Ready del pod  ·  HTTPS :6443", color=G, sw=1.4, dash="6,3",
        lsize=9.4, lpos=0.22)

# 6. el endpoints controller mantiene el EndpointSlice
s.arrow([(928, 290), (830, 290), (830, 435), (720, 435)],
        "añade y retira\nendpoints (Ready)", color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.52)

# 7. el ReplicaSet controller reconcilia replicas = 4
s.arrow([(1150, 318), (1150, 528), (1100, 528), (1100, 556)],
        "reconcilia\nreplicas = 4", color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.30)

# 8. el node controller marca NotReady y desaloja
s.arrow([(998, 390), (998, 462), (1448, 462), (1448, 866), (745, 866), (745, 744)],
        "marca NotReady, aplica el taint unreachable:NoExecute y desaloja (t = 47 s / t = 348 s)",
        color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.64)

# 9. kubectl -> apiserver ; apiserver <-> datastore
s.balljoint(1330, 142, "v")
s.arrow([(1330, 114), (1330, 192)], "", color=K, sw=1.6)
s.text(1344, 172, "HTTPS :6443", size=9.6, fill=K, anchor="start")
s.arrow([(1320, 236), (1320, 262)], "", color=G, sw=1.4, dash="6,3", head_both=True)

# ------------------------------- convenciones --------------------------------
LX, LY = 1530, 62
lh = legend(s, LX, LY, 340, [
    ("pres",  "Presentation Component"),
    ("orch",  "Orchestrator / Communication"),
    ("logic", "Logical Component"),
    ("rprox", "Reverse Proxy Component"),
    ("db:dbrel", "Relational Database"),
    ("frame:node", "Node"),
    ("frame:group", "Sub-patrón del patrón Cluster"),
    ("line::#111111", "Conector síncrono (petición)"),
    ("line:6,3:#555555", "Conector de control / observación"),
])
by = LY + lh + 18
s.body.append('<circle cx="%d" cy="%d" r="5.5" fill="#FFFFFF" stroke="#111" stroke-width="1.3"/>'
              % (LX + 17, by))
s.text(LX + 44, by, "Interfaz provista (bola y zócalo)", size=10.2, fill="#222", anchor="start")

s.text(LX + 170, by + 130,
       "Lectura arquitectural\n\n"
       "El cliente nunca nombra un pod. Entre él y las\n"
       "réplicas hay dos indirecciones independientes:\n"
       "CoreDNS traduce un NOMBRE a una IP virtual, y\n"
       "kube-proxy traduce esa IP VIRTUAL a una IP de\n"
       "pod concreta, elegida al azar en cada conexión.\n\n"
       "Por eso perder una réplica no rompe ninguna\n"
       "referencia: lo único que cambia es el contenido\n"
       "del EndpointSlice, y lo cambia un controlador,\n"
       "no el cliente.\n\n"
       "Obsérvese también que el datastore solo tiene\n"
       "un vecino: el apiserver. Ningún otro componente\n"
       "puede tocar el estado del clúster, y esa es la\n"
       "restricción que organiza la vista de capas.",
       size=10, fill="#333", lh=13.5)

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "02-vista-componentes.svg")
s.save(out)
print(out)
