# -*- coding: utf-8 -*-
import io, os, re, sys, markdown

# Genera build/entregable.html, con los tres diagramas Mermaid y CSS de impresion
# (A4, saltos de pagina que no parten tablas ni diagramas). Se ejecuta desde la raiz
# del repositorio:
#
#   python scripts/make-pdf.py
#
# y despues Chrome en modo headless imprime ese HTML a PDF. Dos detalles que no son
# evidentes:
#
#   1. --virtual-time-budget es imprescindible. Mermaid renderiza los diagramas de
#      forma asincrona; sin ese flag Chrome imprime la pagina antes de que existan
#      los SVG y el PDF sale con los bloques de texto crudos del diagrama.
#   2. NINGUNA ruta pasada a Chrome puede contener espacios. Si los lleva, Chrome
#      parte el argumento y aborta con "Multiple targets are not supported in
#      headless mode". Como este repositorio vive en "D:\lab 8", el PDF se escribe
#      primero en una ruta temporal sin espacios y se mueve despues; la URL del HTML
#      se pasa con el espacio codificado como %20.
#
#   $tmp = Join-Path $env:TEMP "lab8-entregable.pdf"
#   & chrome.exe --headless=new --disable-gpu --no-pdf-header-footer `
#       --run-all-compositor-stages-before-draw --virtual-time-budget=40000 `
#       --user-data-dir=$env:TEMP\cpdf --print-to-pdf=$tmp `
#       "file:///D:/lab%208/build/entregable.html"
#   Move-Item $tmp "Laboratorio8-Reliability-DanielAcosta.pdf" -Force
# Uso:  python scripts/make-pdf.py [fuente.md] [salida.html] [--sin-pie]
#   --sin-pie : no dibuja el pie de figura bajo las capturas (el documento ya
#               lleva su propio parrafo debajo de cada una).
_ARGS = [a for a in sys.argv[1:] if not a.startswith('--')]
_FLAGS = set(a for a in sys.argv[1:] if a.startswith('--'))
SIN_PIE = '--sin-pie' in _FLAGS
SRC = _ARGS[0] if _ARGS else 'README.md'
OUT = _ARGS[1] if len(_ARGS) > 1 else 'build/entregable.html'
# Las rutas de las imagenes se resuelven respecto al markdown, no al cwd.
BASE = os.path.dirname(os.path.abspath(SRC))
os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
print('fuente: %s' % SRC)

src = io.open(SRC, encoding='utf-8').read()

# ---- 1. Extraer los bloques mermaid antes de convertir -----------------------
diagrams = []
def grab(m):
    diagrams.append(m.group(1))
    return '\n@@MERMAID%d@@\n' % (len(diagrams) - 1)
src = re.sub(r'```mermaid\n(.*?)\n```', grab, src, flags=re.S)

# ---- 2. Markdown -> HTML -----------------------------------------------------
# Los titulos necesitan un id para que las referencias internas del README
# ([..](#paso-7--...)) funcionen dentro del PDF. La extension 'toc' los genera,
# pero su slugify no coincide con el de GitHub, donde tambien se lee el README.
# Con este slugify los dos destinos usan exactamente el mismo identificador.
import unicodedata


def gh_slug(value, separator):
    s = re.sub(r'[`*_~\[\]()]', '', value.strip().lower())
    keep = []
    for ch in s:
        if ch in ' -_' or unicodedata.category(ch)[0] in ('L', 'N'):
            keep.append(ch)
    return ''.join(keep).replace(' ', separator)


html = markdown.markdown(
    src,
    extensions=['tables', 'fenced_code', 'attr_list', 'md_in_html',
                'pymdownx.tilde', 'sane_lists', 'toc'],
    extension_configs={'toc': {'slugify': gh_slug, 'separator': '-'}},
    output_format='html5')

# ---- 2 bis. Incrustar las imagenes ------------------------------------------
# Dos tratamientos distintos, y los dos hacen falta:
#
#   .svg          -> se incrusta el XML en linea. Un <img src="...svg"> se
#                    rasteriza al imprimir; en linea sigue siendo vector y se
#                    puede ampliar en el PDF sin perder definicion.
#   .png / .jpeg  -> se incrusta en base64. Chrome imprime el HTML desde %TEMP%
#                    (porque "D:\lab 8" lleva un espacio y Chrome parte el
#                    argumento), asi que cualquier src relativo quedaria sin
#                    resolver y la captura saldria en blanco. base64 quita la
#                    ruta de en medio.
#
# Si el fichero no existe NO se rompe el build: se emite una caja roja con el
# nombre que falta, para que el PDF siga compilando y el hueco se vea de lejos.
import base64

MIME = {'.png': 'image/png', '.jpg': 'image/jpeg',
        '.jpeg': 'image/jpeg', '.gif': 'image/gif'}
stats = {'svg': 0, 'raster': 0, 'falta': []}


def _attr(tag, name):
    mm = re.search(name + r'="([^"]*)"', tag)
    return mm.group(1) if mm else ''


def embed_image(m):
    tag = m.group(0)
    alt, rel = _attr(tag, 'alt'), _attr(tag, 'src')
    cap = '' if SIN_PIE else ('<figcaption>%s</figcaption>' % alt if alt else '')
    ext = os.path.splitext(rel)[1].lower()
    full = os.path.join(BASE, rel)
    if not os.path.exists(full):
        stats['falta'].append(rel)
        return ('<figure class="captura"><div class="hueco">'
                'Imagen pendiente<br>%s</div>%s</figure>' % (rel, cap))
    if ext == '.svg':
        svg = io.open(full, encoding='utf-8').read()
        svg = re.sub(r'<\?xml[^>]*\?>', '', svg).strip()
        svg = re.sub(r'(<svg\b[^>]*?)\s+width="[^"]*"', r'\g<1>', svg, count=1)
        svg = re.sub(r'(<svg\b[^>]*?)\s+height="[^"]*"', r'\g<1>', svg, count=1)
        stats['svg'] += 1
        return '<div class="figura">%s</div>' % svg
    data = base64.b64encode(io.open(full, 'rb').read()).decode('ascii')
    stats['raster'] += 1
    return ('<figure class="captura"><img src="data:%s;base64,%s" alt="%s">%s'
            '</figure>' % (MIME.get(ext, 'image/png'), data,
                           alt.replace('"', '&quot;'), cap))


# Primero se desenvuelve el <p> que Markdown pone alrededor de una imagen sola:
# una <figure> dentro de un <p> es HTML invalido y Chrome la expulsa del parrafo,
# lo que rompe el 'break-inside: avoid' y separa la imagen de su pie.
html = re.sub(r'<p>\s*(<img\b[^>]*?/?>)\s*</p>', r'\g<1>', html)
html = re.sub(r'<img\b[^>]*?/?>', embed_image, html)
print('SVG vectoriales : %d' % stats['svg'])
print('pantallazos     : %d' % stats['raster'])
print('pendientes      : %d  %s' % (len(stats['falta']),
                                    ', '.join(stats['falta'])))

# ---- 3. Reinyectar los diagramas --------------------------------------------
for i, d in enumerate(diagrams):
    d_esc = d.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
    html = html.replace('<p>@@MERMAID%d@@</p>' % i,
                        '<div class="mermaid-wrap"><pre class="mermaid">%s</pre></div>' % d_esc)
    html = html.replace('@@MERMAID%d@@' % i,
                        '<div class="mermaid-wrap"><pre class="mermaid">%s</pre></div>' % d_esc)
assert '@@MERMAID' not in html, 'quedo un placeholder sin reemplazar'
print('diagramas insertados: %d' % len(diagrams))

CSS = u"""
@page { size: A4; margin: 16mm 15mm 18mm 15mm; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body {
  font-family: "Segoe UI", "Helvetica Neue", Arial, sans-serif;
  font-size: 9.6pt; line-height: 1.48; color: #1a1a1a;
  margin: 0; hyphens: auto;
}
h1 { font-size: 21pt; margin: 0 0 2mm 0; line-height: 1.15;
     border-bottom: 2.2pt solid #1a1a1a; padding-bottom: 2.5mm; letter-spacing: -0.3pt; }
h2 { font-size: 14pt; margin: 9mm 0 3mm 0; padding-bottom: 1.4mm;
     border-bottom: 0.6pt solid #b8b8b8; break-after: avoid; break-inside: avoid; }
h3 { font-size: 11.2pt; margin: 6.5mm 0 2.2mm 0; break-after: avoid; break-inside: avoid; }
h4 { font-size: 10pt; margin: 5mm 0 1.8mm 0; color: #333; font-style: italic;
     break-after: avoid; break-inside: avoid; }
h2 + h3, h3 + h4 { margin-top: 3mm; }
p { margin: 0 0 2.6mm 0; text-align: justify; }
a { color: #0b4fa8; text-decoration: none; }
strong { color: #000; }
hr { border: 0; border-top: 0.6pt solid #d8d8d8; margin: 7mm 0; }
ul, ol { margin: 0 0 3mm 0; padding-left: 6.5mm; }
li { margin-bottom: 1.2mm; }
code { font-family: Consolas, "Courier New", monospace; font-size: 8.5pt;
       background: #f1f1f4; padding: 0.3mm 1mm; border-radius: 1.5pt; }
pre { background: #f7f7f9; border: 0.5pt solid #ddd; border-left: 2.2pt solid #777;
      padding: 2.4mm 3mm; margin: 0 0 3.4mm 0; border-radius: 2pt;
      break-inside: avoid; overflow: visible; }
pre code { background: none; padding: 0; font-size: 7.5pt; line-height: 1.32;
           white-space: pre-wrap; word-break: break-word; }
blockquote { margin: 0 0 3.4mm 0; padding: 2.2mm 3mm; background: #fdf8e8;
             border-left: 2.2pt solid #d8a62a; font-size: 9pt; break-inside: avoid; }
blockquote p { margin: 0 0 1.5mm 0; }
blockquote p:last-child { margin-bottom: 0; }
blockquote pre { background: #fff; margin: 1.8mm 0; }
table { border-collapse: collapse; width: 100%; margin: 0 0 3.8mm 0;
        font-size: 8.3pt; break-inside: avoid; }
th { background: #ececf0; text-align: left; font-weight: 600;
     padding: 1.5mm 1.8mm; border: 0.5pt solid #c4c4c4; }
td { padding: 1.5mm 1.8mm; border: 0.5pt solid #d4d4d4; vertical-align: top; }
td code, th code { font-size: 7.6pt; }
tr:nth-child(even) td { background: #fafafb; }
.mermaid-wrap { break-inside: avoid; text-align: center; margin: 0 0 4.5mm 0;
                padding: 2mm 0; }
.mermaid svg { max-width: 100%; height: auto; }
.figura { break-inside: avoid; text-align: center;
          margin: 0 0 4mm 0; }
.figura svg { width: 100%; height: auto; max-height: 232mm; }
figure { margin: 0 0 4.5mm 0; break-inside: avoid; text-align: center; }
.captura img { max-width: 100%; max-height: 112mm; height: auto;
               border: 0.5pt solid #bfbfbf; border-radius: 2pt; }
.captura figcaption { font-size: 7.8pt; color: #555; margin-top: 1.3mm;
                      text-align: center; font-style: italic;
                      line-height: 1.3; }
.hueco { border: 1.2pt dashed #c0392b; color: #c0392b; padding: 12mm 4mm;
         font-size: 9pt; border-radius: 2pt; font-weight: 600; }
"""

doc = u"""<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8">
<title>Laboratorio 8 - Reliability</title>
<style>%s</style>
<script src="https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js"></script>
</head><body>
%s
<script>
mermaid.initialize({
  startOnLoad: false, theme: 'neutral', securityLevel: 'loose',
  flowchart: { htmlLabels: true, useMaxWidth: true, nodeSpacing: 28, rankSpacing: 34 },
  sequence:  { useMaxWidth: true, width: 150, mirrorActors: false },
  themeVariables: { fontSize: '12px', fontFamily: 'Segoe UI, Arial, sans-serif' }
});
(async () => {
  try { await mermaid.run({ querySelector: '.mermaid' }); }
  catch (e) { document.title = 'MERMAID-ERROR: ' + e.message; }
  document.body.setAttribute('data-ready', '1');
})();
</script>
</body></html>""" % (CSS, html)

io.open(OUT, 'w', encoding='utf-8', newline='\n').write(doc)
print('escrito: %s  (%d KB)' % (OUT, len(doc) // 1024))
