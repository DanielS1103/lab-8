# -*- coding: utf-8 -*-
"""Vista de Descomposición — Laboratorio 8."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, esc

# ---------------------------------------------------------------- el arbol --
TREE = ("Patrón\nCluster", [
    ("Replication", [
        ("Declaración\nde 4 réplicas", [("número\ndeseado", []),
                                        ("selector de\nréplicas", [])]),
        ("Controlador\nde réplicas", [("reconciliación\ncontinua", []),
                                      ("Paso 8 —\nvuelve a 4/4", [])]),
    ]),
    ("Hot Spare", [
        ("Réplicas\ncalientes", [("sin arranque\nen frío", []),
                                 ("Paso 11 —\n99.70 %", [])]),
        ("Reparto entre\nnodos", [("preferencia de\nseparación", []),
                                  ("límite de\ndesequilibrio", [])]),
        ("Reubicación\ntras un fallo", [("marca de nodo\ninalcanzable", []),
                                        ("espera\n300 → 20 s", [])]),
    ]),
    ("Service\nDiscovery", [
        ("Servidor de\nnombres", [("registro del\nnombre", []),
                                  ("Paso 6 —\nresuelve", [])]),
        ("Punto de\nacceso", [("dirección\nestable", []),
                              ("puerta en\ncada nodo", [])]),
    ]),
    ("Internal Load\nBalancing", [
        ("Balanceador\nde carga", [("selección\naleatoria", []),
                                   ("Paso 7 — 200\npeticiones", [])]),
        ("Registro de\nréplicas", [("solo réplicas\nsanas", []),
                                   ("Paso 18 —\nnodo remoto", [])]),
        ("Comprobación\nde salud", [("cada 5\nsegundos", []),
                                    ("retira del\nreparto", [])]),
    ]),
])

LEVELS = [
    ("#1565C0", "#FFFFFF", 56, 11.0, "Nivel 1: Raíz"),
    ("#55708C", "#FFFFFF", 50, 10.0, "Nivel 2: Módulos principales"),
    ("#F3C99A", "#2B2B2B", 46, 8.8,  "Nivel 3: Submódulos"),
    ("#FFFFFF", "#2B2B2B", 44, 7.8,  "Nivel 4: Funcionalidades"),
]

LEAF_PITCH = 108
MARGIN = 70
ROW_Y = [112, 300, 500, 720]

# ------------------------------------------------------- layout tipo "tidy" --
leaves = []


def assign(node, depth):
    label, kids = node
    if not kids:
        x = MARGIN + len(leaves) * LEAF_PITCH + LEAF_PITCH / 2.0
        leaves.append(x)
        return {"label": label, "depth": depth, "x": x, "kids": []}
    ch = [assign(k, depth + 1) for k in kids]
    return {"label": label, "depth": depth,
            "x": (ch[0]["x"] + ch[-1]["x"]) / 2.0, "kids": ch}


root = assign(TREE, 0)
W = int(MARGIN * 2 + len(leaves) * LEAF_PITCH)
H = 880
s = Svg(W, H, "Vista de Descomposición — el patrón Cluster desglosado hasta la evidencia")


def draw(n):
    fill, fg, r, fs, _ = LEVELS[n["depth"]]
    y = ROW_Y[n["depth"]]
    for c in n["kids"]:
        cy = ROW_Y[c["depth"]]
        s.body.append('<path d="M %.1f %.1f L %.1f %.1f" stroke="#9A9A9A" '
                      'stroke-width="1.2" fill="none" marker-end="url(#ah)"/>'
                      % (n["x"], y + r, c["x"], cy - LEVELS[c["depth"]][2]))
        draw(c)
    s.body.append('<circle cx="%.1f" cy="%.1f" r="%.1f" fill="%s" stroke="#4A4A4A" '
                  'stroke-width="1.3"/>' % (n["x"], y, r, fill))
    s.text(n["x"], y, n["label"], size=fs, fill=fg, weight="600", lh=fs + 1.6)


draw(root)

# -------------------------------- leyenda de niveles -------------------------
lx, ly = W - 330, 62
s.rect(lx, ly, 300, 128, "#FFFFFF", "#999999", 1.2, rx=8)
for i, (fill, fg, r, fs, name) in enumerate(LEVELS):
    yy = ly + 24 + i * 26
    s.rect(lx + 16, yy - 9, 40, 18, fill, "#4A4A4A", 1.1, rx=3)
    s.text(lx + 66, yy, name, size=10.4, fill="#222", anchor="start")

s.text(MARGIN + 6, H - 54,
       "Los nodos del Nivel 4 que empiezan por «§» no son funcionalidades sino la evidencia medida que las demuestra, "
       "con el apartado de este informe donde se encuentra.",
       size=10.5, fill="#444", anchor="start")
s.text(MARGIN + 6, H - 32,
       "El diagrama es vectorial: puede ampliarse sin pérdida. La misma descomposición está escrita como lista justo debajo de la figura.",
       size=10.5, fill="#444", anchor="start")

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "04-vista-descomposicion.svg")
s.save(out)
print(out, W, H)
