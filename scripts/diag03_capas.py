# -*- coding: utf-8 -*-
"""Vista de Capas (tiers) — Laboratorio 8."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, KINDS, legend

W, H = 1700, 1105
s = Svg(W, H, "Vista de Capas")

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
              ["peticiones desde fuera"], "pres")
c2 = tiercomp(500, T1 + 26, 300, "Cliente interno",
              ["peticiones desde dentro"], "pres")
c3 = tiercomp(890, T1 + 26, 300, "Consola de administración",
              ["operación y observación"], "pres")

T2 = 254
tier(T2, 148, "Service Discovery & Load Balancing Tier")
d1 = tiercomp(96, T2 + 26, 262, "Servidor de nombres", ["resolución de nombres",
                                                        "nombre → dirección"], "logic")
d2 = tiercomp(394, T2 + 26, 262, "Punto de acceso", ["dirección estable",
                                                     "entrada por cualquier nodo"], "orch")
d3 = tiercomp(692, T2 + 26, 262, "Balanceador de carga", ["reparto en cada nodo",
                                                          "selección aleatoria"], "rprox")
d4 = tiercomp(990, T2 + 26, 262, "Registro de réplicas", ["destinos disponibles",
                                                          "filtrado por salud"], "logic")

T3 = 464
tier(T3, 122, "Workload Tier")
for i in range(4):
    tiercomp(96 + i * 298, T3 + 26, 262, "Réplica del componente",
             ["réplica %d de 4" % (i + 1)], "logic", hsize=9.6)

T4 = 648
tier(T4, 122, "Node Agent Tier")
tiercomp(150, T4 + 26, 300, "Agente local", ["salud y ciclo de vida"], "logic")
tiercomp(540, T4 + 26, 300, "Motor de contenedores", ["ejecuta las réplicas"], "logic")
tiercomp(930, T4 + 26, 300, "Agente de VPN", ["túnel cifrado entre nodos"], "orch")

T5 = 832
tier(T5, 122, "Control Plane Tier")
tiercomp(150, T5 + 26, 300, "Servidor de control", ["única puerta al estado"], "orch")
tiercomp(540, T5 + 26, 300, "Controladores", ["réplicas · disponibilidad · nodos"], "logic")
tiercomp(930, T5 + 26, 300, "Planificador", ["asigna réplica → nodo"], "logic")

T6 = 1012
tier(T6, 74, "State Tier")
s.db(590, T6 + 12, 180, 56, "Almacén de estado", "dbrel", size=9.6)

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
au(300, T5 + 116, 620, T6, "allowed-to-use\n(solo el servidor de control)")

# salto de capa: el servidor de nombres y el balanceador consultan el control
s.arrow([(1270, T2 + 90), (1330, T2 + 90), (1330, T5 + 60), (1260, T5 + 60)],
        "allowed-to-use  (salto de capa)\nel servidor de nombres y el balanceador consultan\nal servidor de control para conocer los cambios",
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

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "03-vista-capas.svg")
s.save(out)
print(out)
