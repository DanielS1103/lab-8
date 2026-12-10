# -*- coding: utf-8 -*-
"""Vista de Capas (tiers) — Laboratorio 8."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, KINDS, legend

W, H = 1700, 1105
s = Svg(W, H, "Vista de Capas — relación allowed-to-use entre los niveles del clúster")

G = "#444444"
X0, TW = 60, 1200


def tier(y, h, name):
    """Caja de capa con la pestana de titulo arriba a la izquierda, como la notacion."""
    s.frame(X0, y, TW, h, "", "tier")
    tw = len(name) * 7.6 + 26
    s.rect(X0 + 12, y - 14, tw, 28, "#FFFFFF", "#444444", 1.4, rx=3)
    s.text(X0 + 12 + tw / 2.0, y, name, size=12.5, weight="700", fill="#222")


def tiercomp(x, y, w, header, rows, kind, hsize=10, rsize=9.2):
    """Componente de la vista de capas: cabecera coloreada + franjas de logica interna."""
    fill, stroke, fg = KINDS[kind]
    hh = 34 if "\n" not in header else 46
    rh = 26
    tot = hh + len(rows) * rh
    s.rect(x, y, w, tot, "#FFFFFF", stroke, 1.3)
    s.rect(x, y, w, hh, fill, stroke, 1.3)
    tabw, tabh = 13, 7
    for dy in (hh * 0.30 - tabh / 2.0, hh * 0.64 - tabh / 2.0):
        s.rect(x - tabw / 2.0, y + dy, tabw, tabh, fill, stroke, 1.1, rx=1)
    s.text(x + w / 2.0 + 4, y + hh / 2.0, header, size=hsize, fill=fg, weight="600", lh=hsize + 2)
    for i, r in enumerate(rows):
        ry = y + hh + i * rh
        s.rect(x, ry, w, rh, fill, stroke, 1.0, rx=0, op=0.22)
        s.text(x + w / 2.0, ry + rh / 2.0, r, size=rsize, fill="#1A1A1A")
    return (x, y, w, tot)


def au(x1, y1, x2, y2, label="allowed-to-use", lsize=9.2, mid=None):
    pts = [(x1, y1)] + ([(x1, mid), (x2, mid)] if mid else []) + [(x2, y2)]
    s.arrow(pts, label, dash="6,4", color=G, sw=1.3, lsize=lsize)


# ================================== capas ====================================
T1 = 74
tier(T1, 118, "Client Tier")
c1 = tiercomp(110, T1 + 26, 300, "Cliente externo",
              ["bash loadtest.sh · curl"], "pres")
c2 = tiercomp(500, T1 + 26, 300, "Cliente interno al clúster",
              ["cualquier pod del clúster"], "pres")
c3 = tiercomp(890, T1 + 26, 300, "kubectl",
              ["operación y observación"], "pres")

T2 = 254
tier(T2, 148, "Service Discovery & Load Balancing Tier")
d1 = tiercomp(96, T2 + 26, 262, "CoreDNS", ["resolución de nombres",
                                            "svc.cluster.local → ClusterIP"], "logic")
d2 = tiercomp(394, T2 + 26, 262, "Service", ["IP virtual estable",
                                             "NodePort 30080 → 8000"], "orch")
d3 = tiercomp(692, T2 + 26, 262, "kube-proxy", ["reglas iptables por nodo",
                                                "selección aleatoria"], "rprox")
d4 = tiercomp(990, T2 + 26, 262, "EndpointSlice", ["pool de destinos",
                                                   "filtrado por Ready"], "logic")

T3 = 464
tier(T3, 122, "Workload Tier")
for i, (nm, nd) in enumerate([("réplica 1", "machine-a"), ("réplica 2", "machine-a"),
                              ("réplica 3", "machine-b"), ("réplica 4", "cloud-azure")]):
    tiercomp(96 + i * 298, T3 + 26, 262, "pod reliability-component",
             ["%s  ·  %s" % (nm, nd)], "logic", hsize=9.6)

T4 = 648
tier(T4, 122, "Node Agent Tier")
tiercomp(150, T4 + 26, 300, "kubelet", ["sondas y ciclo de vida del pod"], "logic")
tiercomp(540, T4 + 26, 300, "containerd", ["runtime de contenedores"], "logic")
tiercomp(930, T4 + 26, 300, "tailscaled", ["plano de datos cifrado (VPN)"], "orch")

T5 = 832
tier(T5, 122, "Control Plane Tier")
tiercomp(150, T5 + 26, 300, "kube-apiserver", ["única puerta al estado"], "orch")
tiercomp(540, T5 + 26, 300, "controller-manager", ["ReplicaSet · endpoints · node"], "logic")
tiercomp(930, T5 + 26, 300, "scheduler", ["asignación pod → nodo"], "logic")

T6 = 1012
tier(T6, 74, "State Tier")
s.db(590, T6 + 12, 180, 56, "datastore SQLite", "dbrel", size=9.6)

# ============================ allowed-to-use =================================
au(260, T1 + 112, 227, T2)
au(650, T1 + 112, 525, T2, "")
au(1040, T1 + 112, 1121, T2, "")
au(227, T2 + 142, 227, T3, "")
au(525, T2 + 142, 525, T3, "")
au(823, T2 + 142, 823, T3, "allowed-to-use")
au(1121, T2 + 142, 1121, T3, "")
au(300, T3 + 116, 300, T4, "allowed-to-use")
au(690, T3 + 116, 690, T4, "")
au(300, T4 + 116, 300, T5, "allowed-to-use")
au(690, T4 + 116, 690, T5, "")
au(1080, T4 + 116, 1080, T5, "")
au(300, T5 + 116, 620, T6, "allowed-to-use\n(solo el apiserver)")

# salto de capa: kube-proxy y CoreDNS observan el apiserver
s.arrow([(1270, T2 + 90), (1330, T2 + 90), (1330, T5 + 60), (1260, T5 + 60)],
        "allowed-to-use  (salto de capa)\nCoreDNS y kube-proxy observan el apiserver\npara enterarse de Services y EndpointSlices",
        dash="6,4", color="#B03030", sw=1.3, lsize=9.2, lpos=0.5, lcolor="#8C1F1F")

# ------------------------------ convenciones ---------------------------------
LX, LY = 1312, 74
lh = legend(s, LX, LY, 348, [
    ("pres",  "Presentation Component"),
    ("orch",  "Orchestrator / Communication"),
    ("logic", "Logical Component"),
    ("db:dbrel", "Relational Database"),
    ("frame:tier", "Tier (capa)"),
    ("line:6,4:#444444", "allowed-to-use"),
    ("line:6,4:#B03030", "allowed-to-use con salto de capa"),
])

s.text(LX + 174, LY + lh + 150,
       "Qué restringe esta vista\n\n"
       "Las capas están ordenadas por quién puede usar\n"
       "a quién, no por dónde se ejecuta cada cosa: los\n"
       "seis niveles conviven en las mismas tres máquinas.\n\n"
       "La restricción que de verdad sostiene la fiabilidad\n"
       "es la última: el State Tier tiene un único vecino.\n"
       "Ni los controladores, ni el scheduler, ni el kubelet\n"
       "tocan el datastore; todos pasan por el apiserver,\n"
       "que es quien valida, versiona y notifica cada\n"
       "cambio. Por eso el estado del clúster no puede\n"
       "quedar inconsistente aunque caiga un nodo entero\n"
       "en mitad de una escritura.\n\n"
       "El Workload Tier, en cambio, no puede usar nada\n"
       "de lo que tiene debajo: un pod no sabe que existe\n"
       "un apiserver. Esa ignorancia es lo que permite\n"
       "reemplazarlo sin coordinación.",
       size=10, fill="#333", lh=13.5)

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "03-vista-capas.svg")
s.save(out)
print(out)
