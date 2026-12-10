# -*- coding: utf-8 -*-
"""Vista de Componentes y Conectores — Laboratorio 8.

Criterios de esta vista:
  - NO se dibujan nodos ni maquinas: donde vive cada cosa es asunto de la vista
    de despliegue. Aqui solo hay componentes de ejecucion y sus conectores.
  - NO se declaran puertos ni direcciones: un conector se rotula con el TIPO de
    conexion (HTTP, DNS, ...), no con su configuracion.
  - Los componentes llevan nombres funcionales: dicen lo que hacen, no como se
    llama el programa que los implementa.
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from svgkit import Svg, legend

W, H = 1900, 940
s = Svg(W, H, "Vista de Componentes y Conectores")

K = "#111111"      # conector sincrono (peticion)
G = "#555555"      # conector de control / observacion

# ------------------------------- clientes ------------------------------------
s.comp(70, 62, 250, 52, "Cliente externo", "pres", size=11)
s.comp(400, 62, 250, 52, "Cliente interno", "pres", size=11)
s.comp(1240, 62, 180, 52, "Consola de\nadministración", "pres", size=10.5)

# --------------------- sub-patrón 1: Service Discovery -----------------------
s.frame(372, 156, 440, 150, "SERVICE DISCOVERY", "group", lsize=11.5,
        lanchor="middle", lcolor="#333")
s.comp(390, 198, 170, 66, "Servidor\nde nombres", "logic", size=10.5)
s.comp(630, 190, 172, 84, "Punto de acceso\nal servicio\n\n(dirección estable)",
       "orch", size=10)

# ----------------- sub-patrón 2: Internal Load Balancing ---------------------
s.frame(70, 348, 690, 160, "INTERNAL LOAD BALANCING", "group", lsize=11.5,
        lanchor="middle", lcolor="#333")
s.comp(104, 392, 268, 86, "Balanceador\nde carga\n\n(reparto aleatorio)", "rprox", size=10.2)
s.comp(450, 400, 270, 70, "Registro de réplicas\ndisponibles", "logic", size=10.2)

# ------------- sub-patrones 3 y 4: Replication + Hot Spare -------------------
s.frame(70, 556, 1350, 186, "REPLICATION  +  HOT SPARE",
        "group", lsize=11.5, lanchor="middle", lcolor="#333")
pods = []
for i in range(4):
    px = 110 + i * 330
    s.comp(px, 606, 280, 104,
           "Réplica del componente\n(%d de 4)\n\nAtiende peticiones\nInforma de su salud" % (i + 1),
           "logic", size=10)
    pods.append((px, 606, 280, 104))

# ------------------------------- control -------------------------------------
s.frame(900, 156, 520, 272, "CONTROL DEL CLÚSTER", "group", lsize=11.5,
        lanchor="middle", lcolor="#333")
s.comp(928, 192, 464, 44, "Servidor de control", "orch", size=11.5)
s.comp(928, 262, 140, 56, "Controlador de\ndisponibilidad", "logic", size=9.8)
s.comp(1080, 262, 140, 56, "Controlador\nde réplicas", "logic", size=9.8)
s.comp(928, 334, 140, 56, "Controlador\nde nodos", "logic", size=9.8)
s.comp(1080, 334, 140, 56, "Planificador", "logic", size=9.8)
s.db(1248, 262, 144, 128, "Almacén\nde estado", "dbrel", size=10)

s.comp(104, 782, 268, 56, "Agente local", "logic", size=11)

# ================================ conectores =================================
# 1. cliente externo -> balanceador (no pasa por el servidor de nombres)
s.balljoint(195, 136, "v")
s.arrow([(195, 114), (195, 392)], "HTTP", color=K, sw=1.6, lsize=10, lpos=0.62)

# 2. cliente interno -> nombres -> punto de acceso -> balanceador
s.balljoint(475, 136, "v")
s.arrow([(475, 114), (475, 198)], "DNS", color=K, sw=1.6, lsize=10)
s.arrow([(560, 231), (630, 231)], "", color=K, sw=1.6)
s.text(595, 218, "resuelve", size=8.8, fill="#333")
s.arrow([(716, 274), (716, 324), (238, 324), (238, 392)],
        "HTTP", color=K, sw=1.6, lsize=10, lpos=0.55)

# 3. el registro define el pool sobre el que se reparte
s.arrow([(450, 435), (372, 435)], "define\nel pool", color=G, sw=1.4, dash="6,3", lsize=9.4)

# 4. balanceador -> réplicas
s.balljoint(238, 500, "v")
for p in pods:
    s.arrow([(238, 478), (238, 528), (p[0] + p[2] / 2.0, 528), (p[0] + p[2] / 2.0, 606)],
            "", color=K, sw=1.5)
s.text(262, 516, "HTTP  ·  destino elegido al azar", size=10, fill=K, anchor="start")

# 5. el agente local comprueba la salud y publica el estado
s.arrow([(238, 782), (238, 744)], "", color=G, sw=1.4, dash="6,3")
s.text(248, 764, "comprueba la salud de cada réplica", size=9.4, fill=G, anchor="start")
s.arrow([(372, 810), (1480, 810), (1480, 214), (1392, 214)],
        "publica el estado observado", color=G, sw=1.4, dash="6,3",
        lsize=9.4, lpos=0.22)

# 6. el controlador de disponibilidad mantiene el registro
s.arrow([(928, 290), (830, 290), (830, 435), (720, 435)],
        "añade y retira\nréplicas sanas", color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.52)

# 7. el controlador de réplicas repone las que falten
s.arrow([(1150, 318), (1150, 528), (1100, 528), (1100, 556)],
        "repone las\nréplicas que falten", color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.62)

# 8. el controlador de nodos detecta la perdida y ordena reubicar
s.arrow([(998, 390), (998, 462), (1448, 462), (1448, 866), (745, 866), (745, 744)],
        "detecta la pérdida de un nodo y ordena reubicar sus réplicas",
        color=G, sw=1.4, dash="6,3", lsize=9.4, lpos=0.64)

# 9. consola -> servidor de control ; servidor de control <-> almacen
s.balljoint(1330, 142, "v")
s.arrow([(1330, 114), (1330, 192)], "", color=K, sw=1.6)
s.text(1344, 172, "HTTPS", size=10, fill=K, anchor="start")
s.arrow([(1320, 236), (1320, 262)], "", color=G, sw=1.4, dash="6,3", head_both=True)

# ------------------------------- convenciones --------------------------------
LX, LY = 1530, 62
lh = legend(s, LX, LY, 340, [
    ("pres",  "Presentation Component"),
    ("orch",  "Orchestrator / Communication"),
    ("logic", "Logical Component"),
    ("rprox", "Reverse Proxy Component"),
    ("db:dbrel", "Relational Database"),
    ("frame:group", "Agrupación funcional"),
    ("line::#111111", "Conector síncrono (petición)"),
    ("line:6,3:#555555", "Conector de control / observación"),
])
by = LY + lh + 18
s.body.append('<circle cx="%d" cy="%d" r="5.5" fill="#FFFFFF" stroke="#111" stroke-width="1.3"/>'
              % (LX + 17, by))
s.text(LX + 44, by, "Interfaz provista (bola y zócalo)", size=10.2, fill="#222", anchor="start")

out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "diagrams", "02-vista-componentes.svg")
s.save(out)
print(out)
