# -*- coding: utf-8 -*-
"""Vista de Despliegue — Laboratorio 8."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, legend

W, H = 1700, 1035
s = Svg(W, H, "Vista de Despliegue — clúster k3s híbrido (Fase 1 + Fase 2)")

GREY = "#555555"


def deployed(svg, cx, cy, cw, ch, env_label, cont_label, comps, port_labels,
             env_pad=15):
    """Caja contenedor + entorno, con flechas 'Deployed-in' desde los componentes."""
    svg.frame(cx, cy, cw, ch, cont_label, "cont", lsize=10, lanchor="middle")
    ex, ey = cx + env_pad, cy + 22
    ew, eh = cw - 2 * env_pad, ch - 22 - env_pad
    svg.frame(ex, ey, ew, eh, "", "env")
    svg.text(ex + ew / 2.0, ey + eh / 2.0, env_label, size=10.2, fill="#1A237E", lh=12)
    for (c, p) in zip(comps, port_labels):
        x1 = c[0] + c[2] / 2.0
        y1 = c[1] + c[3]
        svg.arrow([(x1, y1), (x1, cy - 14), (cx + cw / 2.0, cy - 14), (cx + cw / 2.0, cy)],
                  p, dash="2,3", color=GREY, sw=1.1, lsize=9, lpos=0.5)
    return (cx, cy, cw, ch)


# ============================ frontera: red física ===========================
s.frame(18, 44, 1300, H - 70, "Red física  ·  LAN host-only 192.168.56.0/24  +  Internet",
        "netphy", lsize=12, lanchor="middle")

# ------------------------------ node 0 — Windows -----------------------------
s.frame(44, 78, 1248, 118, "node 0 — Equipo del estudiante (operación del clúster)",
        "node", lsize=11.5, lanchor="middle")
s.rect(62, 108, 268, 62, "#FFFDF2", "#C9C4A8", 1, rx=3)
s.text(196, 139, "RAM: 16 GB  ·  CPU: x86-64\nOS: Windows 11\nDISK: SSD NVMe", size=10, fill="#4A4636")
k = (392, 116, 160, 46)
s.comp(k[0], k[1], k[2], k[3], "kubectl v1.36.1", "pres")
deployed(s, 700, 106, 300, 70, "env · PowerShell 5.1", "container", [], [])
s.arrow([(k[0] + k[2], k[1] + k[3] / 2.0), (700, 106 + 35)], "Deployed-in",
        dash="2,3", color=GREY, sw=1.1, lsize=9)
s.text(1150, 141, "kubeconfig →  https://192.168.56.10:6443", size=10, fill="#444", italic=True)

# ====================== frontera: red de pods (overlay) ======================
OV_Y = 214
s.frame(44, OV_Y, 1248, H - OV_Y - 44,
        "Red de pods  ·  overlay VXLAN 10.42.0.0/16 sobre tailscale0  ·  MTU 1230", "netovl",
        lsize=11.5, lanchor="middle")

# ------------------------- node 1 — machine-a --------------------------------
n1y, n1h = OV_Y + 34, 390
s.frame(66, n1y, 1204, n1h, "node 1 — machine-a  ·  control plane + worker", "node",
        lsize=11.5, lanchor="middle")
s.rect(84, n1y + 30, 258, 74, "#FFFDF2", "#C9C4A8", 1, rx=3)
s.text(213, n1y + 67, "RAM: 2.5 GB · CPU: 2 vCPU x86-64\nOS: Ubuntu 24.04.5 LTS\nLAN 192.168.56.10\ntailnet 100.120.100.88",
       size=9.6, fill="#4A4636", lh=11)

cw_, ch_ = 146, 42
row = n1y + 34
xs = [372, 532, 692, 852, 1012]
labels = [("kube-apiserver", "orch"), ("scheduler", "logic"), ("controller-manager", "logic"),
          ("kubelet", "logic"), ("kube-proxy\n(iptables)", "rprox")]
comps = []
for x, (lb, kd) in zip(xs, labels):
    s.comp(x, row, cw_, ch_, lb, kd, size=10)
    comps.append((x, row, cw_, ch_))
deployed(s, 560, n1y + 128, 500, 74,
         "env · k3s v1.37.3+k3s1  ·  binario único Go  ·  systemd", "container",
         comps, [":6443", "", "", ":10250", ""])
s.db(96, n1y + 128, 150, 74, "datastore\nSQLite", "dbrel", size=9.6)
s.arrow([(246, n1y + 165), (560, n1y + 165)], "Deployed-in\n/var/lib/rancher/k3s",
        dash="2,3", color=GREY, sw=1.1, lsize=9)

ts = (96, n1y + 232, 146, 42)
s.comp(ts[0], ts[1], ts[2], ts[3], "tailscaled", "orch", size=10)
deployed(s, 300, n1y + 222, 232, 62, "env · Tailscale · systemd", "container", [], [])
s.arrow([(ts[0] + ts[2], ts[1] + 21), (300, n1y + 253)], ":41641",
        dash="2,3", color=GREY, sw=1.1, lsize=9)

p1 = (588, n1y + 232, 170, 42)
p2 = (772, n1y + 232, 170, 42)
s.comp(p1[0], p1[1], p1[2], p1[3], "pod reliability-\ncomponent  réplica 1", "logic", size=9.6)
s.comp(p2[0], p2[1], p2[2], p2[3], "pod reliability-\ncomponent  réplica 2", "logic", size=9.6)
deployed(s, 600, n1y + 312, 340, 62, "env · python:3.11-slim · uvicorn + FastAPI",
         "container · containerd 2.3.7", [p1, p2], [":8000", ":8000"])
cd = (990, n1y + 232, 146, 42)
s.comp(cd[0], cd[1], cd[2], cd[3], "CoreDNS", "logic", size=10)
deployed(s, 972, n1y + 312, 182, 62, "env · coredns", "container · containerd", [cd], [":53"])

# --------------------- nodos 2 y 3 (worker, misma plantilla) -----------------
def worker(x0, y0, w0, title, spec, k3s_env, py_env, replica):
    h0 = 290
    s.frame(x0, y0, w0, h0, title, "node", lsize=11.5, lanchor="middle")
    s.rect(x0 + 18, y0 + 30, 268, 74, "#FFFDF2", "#C9C4A8", 1, rx=3)
    s.text(x0 + 152, y0 + 67, spec, size=9.6, fill="#4A4636", lh=11)
    a1 = (x0 + 320, y0 + 30, 118, 36)
    a2 = (x0 + 446, y0 + 30, 118, 36)
    s.comp(a1[0], a1[1], a1[2], a1[3], "kubelet", "logic", size=9.6)
    s.comp(a2[0], a2[1], a2[2], a2[3], "kube-proxy", "rprox", size=9.6)
    deployed(s, x0 + 330, y0 + 92, 232, 46, k3s_env, "container", [a1, a2], [":10250", ""], env_pad=9)
    t = (x0 + 18, y0 + 122, 118, 36)
    s.comp(t[0], t[1], t[2], t[3], "tailscaled", "orch", size=9.6)
    deployed(s, x0 + 152, y0 + 118, 164, 46, "env · Tailscale · systemd", "container", [], [], env_pad=9)
    s.arrow([(t[0] + t[2], t[1] + 18), (x0 + 152, y0 + 141)], ":41641",
            dash="2,3", color=GREY, sw=1.1, lsize=9)
    q = (x0 + 350, y0 + 180, 190, 40)
    s.comp(q[0], q[1], q[2], q[3], "pod reliability-\ncomponent  réplica %d" % replica, "logic", size=9.3)
    deployed(s, x0 + 330, y0 + 236, 240, 48, py_env, "container · containerd", [q], [":8000"], env_pad=9)
    return t


n2y = n1y + n1h + 24
t2 = worker(66, n2y, 592, "node 2 — machine-b  ·  worker",
            "RAM: 1.5 GB · CPU: 1 vCPU x86-64\nOS: Ubuntu 24.04.5 LTS\nLAN 192.168.56.11\ntailnet 100.103.95.51",
            "env · k3s agent v1.37.3 · systemd",
            "env · python:3.11-slim · uvicorn + FastAPI", 3)
t3 = worker(678, n2y, 592, "node 3 — cloud-azure  ·  worker remoto",
            "RAM: 1 GB · CPU: 2 vCPU ARM64 (Ampere)\nAzure Standard_B2pts_v2 · northcentralus\npública 65.52.233.11\ntailnet 100.113.21.69",
            "env · k3s agent v1.37.3 · aarch64",
            "env · python:3.11-slim · uvicorn · arm64", 4)

# ---------------------------- enlaces de red ---------------------------------
# kubectl -> apiserver: entra por el borde superior, sin cruzar la fila de componentes
s.arrow([(472, 162), (472, 228), (445, 228), (445, n1y + 34)],
        "HTTPS :6443", color="#111", sw=1.7, lsize=10, lpos=0.13)

# Bus de la VPN: una linea horizontal y tres bajantes a cada tailscaled
BUS = n2y + 306
s.arrow([(96, n1y + 253), (55, n1y + 253), (55, BUS)], "", color="#7B3FA0", sw=1.5, dash="7,4", head=False)
s.arrow([(143, n2y + 158), (143, BUS)], "", color="#7B3FA0", sw=1.5, dash="7,4", head=False)
s.arrow([(755, n2y + 158), (755, BUS)], "", color="#7B3FA0", sw=1.5, dash="7,4", head=False)
s.arrow([(55, BUS), (900, BUS)],
        "VPN Tailscale · WireGuard  —  túnel directo entre los tres nodos (100.64.0.0/10)",
        color="#7B3FA0", sw=1.8, dash="7,4", lsize=10, lcolor="#5B2A7A", head=False)

# ------------------------------- convenciones --------------------------------
legend(s, 1346, 78, 334, [
    ("pres",  "Presentation Component"),
    ("orch",  "Orchestrator / Communication"),
    ("logic", "Logical Component"),
    ("rprox", "Reverse Proxy Component"),
    ("db:dbrel", "Relational Database"),
    ("frame:node", "Node"),
    ("frame:cont", "Container"),
    ("frame:env",  "Environment"),
    ("line:10,4,2,4:#111111", "Red física"),
    ("line:9,5:#2E9E2E",      "Red de pods (overlay VXLAN)"),
    ("line:7,4:#7B3FA0",      "VPN WireGuard (tailnet)"),
    ("line:2,3:#555555",      "Deployed-in"),
])

s.text(1513, 470,
       "Nota · k3s empaqueta apiserver, scheduler,\n"
       "controller-manager, kubelet y kube-proxy en\n"
       "un único binario Go: los cinco componentes\n"
       "comparten entorno de ejecución.",
       size=10, fill="#444", lh=13)
s.text(1513, 560,
       "Nota · el datastore es SQLite embebido, no\n"
       "etcd: k3s lo usa por defecto en clústeres\n"
       "de un solo servidor.",
       size=10, fill="#444", lh=13)

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "01-vista-despliegue.svg")
s.save(out)
print(out)
