# -*- coding: utf-8 -*-
"""
Mini biblioteca para dibujar diagramas arquitecturales en SVG.

Existe porque Mermaid no sabe anidar nodo > contenedor > entorno respetando la
direccion de cada nivel, que es justo la estructura que pide la notacion del
curso. Aqui las coordenadas son explicitas, asi que el resultado es
determinista: el mismo fichero produce siempre el mismo dibujo.

Primitivas: componente UML (con las dos pestanas), cilindro de base de datos,
caja de nodo / contenedor / entorno, frontera de red, conector etiquetado con
notacion bola-y-zocalo, y recuadro de convenciones.
"""

FONT = "Segoe UI, Helvetica Neue, Arial, sans-serif"

# Paleta del curso (misma semantica de color que los diagramas de referencia).
KINDS = {
    "pres":  ("#D6186C", "#8E0E48", "#FFFFFF"),   # Presentation Component
    "orch":  ("#F57C00", "#A85400", "#FFFFFF"),   # Orchestrator / Communication
    "logic": ("#1565C0", "#0D3F7A", "#FFFFFF"),   # Logical Component
    "brok":  ("#8E1B2E", "#5C101E", "#FFFFFF"),   # Broker Component
    "rprox": ("#29ABE2", "#1A7CA8", "#FFFFFF"),   # Reverse Proxy Component
    "waf":   ("#7B5FA3", "#51396F", "#FFFFFF"),   # WAF Component
    "dbnos": ("#7CB342", "#4F7524", "#FFFFFF"),   # NoSQL Database
    "dbrel": ("#2E7D32", "#17401A", "#FFFFFF"),   # Relational Database
    "spec":  ("#FFFDF2", "#C9C4A8", "#4A4636"),   # nota de recursos del nodo
    "plain": ("#FFFFFF", "#555555", "#222222"),
}

# Estilos de contenedor / frontera.
FRAMES = {
    "node":    ("#FFFFFF", "#111111", 1.8, None),
    "cont":    ("#FFFFFF", "#2E9E2E", 1.3, None),
    "env":     ("#FFFFFF", "#3F51B5", 1.2, None),
    "tier":    ("#FFFFFF", "#444444", 1.4, None),
    "netphy":  ("none",    "#111111", 1.8, "10,4,2,4"),
    "netpriv": ("none",    "#CC2222", 1.6, "10,4,2,4"),
    "netpub":  ("none",    "#CC22CC", 1.6, "10,4,2,4"),
    "netovl":  ("#F4FBF4", "#2E9E2E", 1.6, "9,5"),
    "netvpn":  ("none",    "#7B3FA0", 1.6, "9,5"),
    "group":   ("#FAFAFA", "#BBBBBB", 1.0, "4,3"),
}


def esc(t):
    return (t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


class Svg(object):
    def __init__(self, w, h, title=""):
        self.w, self.h, self.title = w, h, title
        self.body = []

    # ---------------------------------------------------------------- texto
    def text(self, x, y, s, size=11, fill="#222", anchor="middle", weight="normal",
             italic=False, lh=None, family=FONT):
        lh = lh or size + 3
        lines = s.split("\n")
        y0 = y - (len(lines) - 1) * lh / 2.0
        st = ' font-style="italic"' if italic else ''
        out = ['<text x="%.1f" y="%.1f" font-family="%s" font-size="%.1f" fill="%s" '
               'text-anchor="%s" font-weight="%s"%s>' % (x, y0, family, size, fill, anchor, weight, st)]
        for i, ln in enumerate(lines):
            dy = 0 if i == 0 else lh
            out.append('<tspan x="%.1f" dy="%.1f">%s</tspan>' % (x, dy, esc(ln)))
        out.append('</text>')
        self.body.append("".join(out))

    # ------------------------------------------------------------ rectangulo
    def rect(self, x, y, w, h, fill="#fff", stroke="#333", sw=1.0, dash=None, rx=3, op=1.0):
        d = ' stroke-dasharray="%s"' % dash if dash else ''
        self.body.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="%d" '
                         'fill="%s" fill-opacity="%.2f" stroke="%s" stroke-width="%.1f"%s/>'
                         % (x, y, w, h, rx, fill, op, stroke, sw, d))

    # ------------------------------------------------------- componente UML
    def comp(self, x, y, w, h, label, kind="logic", size=11, weight="600"):
        """Componente UML: rectangulo con las dos pestanas en el borde izquierdo."""
        fill, stroke, fg = KINDS[kind]
        self.rect(x, y, w, h, fill, stroke, 1.3)
        tw, th = 13, 7
        for dy in (h * 0.30 - th / 2.0, h * 0.62 - th / 2.0):
            self.rect(x - tw / 2.0, y + dy, tw, th, fill, stroke, 1.1, rx=1)
        self.text(x + w / 2.0 + 4, y + h / 2.0, label, size=size, fill=fg,
                  weight=weight, lh=size + 2)

    # ------------------------------------------------------ cilindro (base)
    def db(self, x, y, w, h, label, kind="dbrel", size=10):
        fill, stroke, fg = KINDS[kind]
        ry = min(11.0, h * 0.16)
        # Cuerpo: laterales rectos + fondo abombado. Se cierra por arriba con una
        # recta que la elipse superior tapa despues, que es como se dibuja un
        # cilindro en SVG sin que aparezca la diagonal del cierre del path.
        p = ('M %.1f %.1f L %.1f %.1f A %.1f %.1f 0 0 0 %.1f %.1f L %.1f %.1f Z'
             % (x, y + ry, x, y + h - ry, w / 2.0, ry, x + w, y + h - ry, x + w, y + ry))
        self.body.append('<path d="%s" fill="%s" stroke="%s" stroke-width="1.3"/>' % (p, fill, stroke))
        self.body.append('<ellipse cx="%.1f" cy="%.1f" rx="%.1f" ry="%.1f" fill="%s" '
                         'stroke="%s" stroke-width="1.3"/>'
                         % (x + w / 2.0, y + ry, w / 2.0, ry, fill, stroke))
        if label:
            self.text(x + w / 2.0, y + ry + (h - ry) / 2.0, label, size=size, fill=fg,
                      weight="600", lh=size + 2)

    # --------------------------------------------------------------- marcos
    def frame(self, x, y, w, h, label="", style="node", lsize=11, lanchor="start",
              lcolor=None, lbg=None):
        fill, stroke, sw, dash = FRAMES[style]
        self.rect(x, y, w, h, fill, stroke, sw, dash, rx=4)
        if label:
            col = lcolor or stroke
            if lanchor == "start":
                tx, ta = x + 11, "start"
            elif lanchor == "end":
                tx, ta = x + w - 11, "end"
            else:
                tx, ta = x + w / 2.0, "middle"
            if lbg:
                bw = len(label) * lsize * 0.58 + 14
                bx = tx - (0 if ta == "start" else (bw if ta == "end" else bw / 2.0))
                self.rect(bx, y - lsize * 0.95, bw, lsize + 7, lbg, stroke, sw, dash, rx=3)
            self.text(tx, y + lsize + 2 if not lbg else y + 2, label, size=lsize,
                      fill=col, anchor=ta, weight="600")

    # ------------------------------------------------------------- conector
    def arrow(self, pts, label="", dash=None, color="#333", sw=1.3, head=True,
              lpos=0.5, lsize=9.5, lbg="#FFFFFF", lcolor=None, head_both=False):
        """pts: [(x,y), ...] polilinea. label se dibuja sobre el segmento medio."""
        d = " ".join(("M" if i == 0 else "L") + " %.1f %.1f" % p for i, p in enumerate(pts))
        da = ' stroke-dasharray="%s"' % dash if dash else ''
        mk = ' marker-end="url(#ah)"' if head else ''
        mk += ' marker-start="url(#ahs)"' if head_both else ''
        self.body.append('<path d="%s" fill="none" stroke="%s" stroke-width="%.1f"%s%s/>'
                         % (d, color, sw, da, mk))
        if label:
            # punto medio de la polilinea por longitud acumulada
            segs, tot = [], 0.0
            for i in range(len(pts) - 1):
                (x1, y1), (x2, y2) = pts[i], pts[i + 1]
                L = ((x2 - x1) ** 2 + (y2 - y1) ** 2) ** 0.5
                segs.append((L, x1, y1, x2, y2)); tot += L
            tgt, acc = tot * lpos, 0.0
            mx, my = pts[0]
            for L, x1, y1, x2, y2 in segs:
                if acc + L >= tgt and L > 0:
                    t = (tgt - acc) / L
                    mx, my = x1 + (x2 - x1) * t, y1 + (y2 - y1) * t
                    break
                acc += L
            lines = label.split("\n")
            tw = max(len(l) for l in lines) * lsize * 0.56 + 8
            th = len(lines) * (lsize + 2) + 4
            self.rect(mx - tw / 2.0, my - th / 2.0, tw, th, lbg, "none", 0, rx=2, op=0.95)
            self.text(mx, my, label, size=lsize, fill=lcolor or color, lh=lsize + 2)

    # ------------------------------------- interfaz provista / requerida UML
    def balljoint(self, x, y, orient="h", r=5.5, color="#333"):
        """Bola-y-zocalo: circulo (interfaz provista) + arco (requerida)."""
        self.body.append('<circle cx="%.1f" cy="%.1f" r="%.1f" fill="#FFFFFF" '
                         'stroke="%s" stroke-width="1.3"/>' % (x, y, r, color))
        R = r + 4
        if orient == "h":
            p = 'M %.1f %.1f A %.1f %.1f 0 0 1 %.1f %.1f' % (x - 2, y - R, R, R, x - 2, y + R)
        else:
            p = 'M %.1f %.1f A %.1f %.1f 0 0 0 %.1f %.1f' % (x - R, y - 2, R, R, x + R, y - 2)
        self.body.append('<path d="%s" fill="none" stroke="%s" stroke-width="1.3"/>' % (p, color))

    # --------------------------------------------------------------- salida
    def save(self, path):
        head = (
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" '
            'viewBox="0 0 %d %d" font-family="%s">\n'
            '<defs>\n'
            '<marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
            'markerHeight="7" orient="auto-start-reverse">'
            '<path d="M 0 1 L 9 5 L 0 9 z" fill="context-stroke"/></marker>\n'
            '<marker id="ahs" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="7" '
            'markerHeight="7" orient="auto-start-reverse">'
            '<path d="M 9 1 L 0 5 L 9 9 z" fill="context-stroke"/></marker>\n'
            '</defs>\n'
            '<rect width="100%%" height="100%%" fill="#FFFFFF"/>\n'
            % (self.w, self.h, self.w, self.h, FONT))
        if self.title:
            head += ('<text x="%.1f" y="26" font-size="17" font-weight="700" fill="#111" '
                     'text-anchor="middle">%s</text>\n' % (self.w / 2.0, esc(self.title)))
        import io
        io.open(path, "w", encoding="utf-8", newline="\n").write(
            head + "\n".join(self.body) + "\n</svg>\n")
        return path


def legend(svg, x, y, w, items, title="Convenciones", cols=1):
    """items: lista de (tipo, etiqueta). tipo: clave de KINDS, 'frame:<estilo>',
    'line:<dash>' o 'db:<kind>'."""
    rowh = 26
    n = len(items)
    per = (n + cols - 1) // cols
    h = 34 + per * rowh + 8
    svg.rect(x, y, w, h, "#FFFFFF", "#999999", 1.2, rx=8)
    svg.text(x + w / 2.0, y + 21, title, size=13, weight="700", fill="#222")
    cw = (w - 20) / float(cols)
    for i, (kind, label) in enumerate(items):
        c, r = i // per, i % per
        cx = x + 12 + c * cw
        cy = y + 36 + r * rowh
        if kind.startswith("frame:"):
            fill, stroke, sw, dash = FRAMES[kind.split(":", 1)[1]]
            svg.rect(cx, cy, 34, 17, fill if fill != "none" else "#FFFFFF", stroke, sw, dash, rx=2)
        elif kind.startswith("db:"):
            svg.db(cx + 5, cy - 2, 24, 21, "", kind.split(":", 1)[1])
        elif kind.startswith("line:"):
            _, dash, col = kind.split(":", 2)
            svg.body.append('<path d="M %.1f %.1f L %.1f %.1f" stroke="%s" stroke-width="1.6" '
                            'fill="none"%s/>' % (cx, cy + 9, cx + 34, cy + 9, col,
                                                 ' stroke-dasharray="%s"' % dash if dash else ''))
        else:
            svg.comp(cx + 4, cy, 30, 17, "", kind)
        svg.text(cx + 42, cy + 9.5, label, size=10.2, fill="#222", anchor="start", lh=11)
    return h
