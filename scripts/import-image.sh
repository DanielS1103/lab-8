#!/usr/bin/env bash
#
# Laboratory 8 — Importa la imagen del componente en el containerd de k3s.
#
# Contraparte de export-image.ps1, para la via sin Docker Hub. Hay que
# ejecutarlo en CADA nodo del cluster: a diferencia de un registro, aqui no hay
# nada que distribuya la imagen sola.
#
#   bash import-image.sh ~/lab8/reliability-component-v1.tar
#
set -euo pipefail

TARBALL="${1:-}"
if [[ -z "${TARBALL}" ]]; then
  echo "Uso: bash import-image.sh <ruta-al-.tar>" >&2
  exit 1
fi
if [[ ! -f "${TARBALL}" ]]; then
  echo "ERROR: no existe ${TARBALL}" >&2
  exit 1
fi
if ! command -v k3s >/dev/null 2>&1; then
  echo "ERROR: k3s no esta instalado en este nodo." >&2
  echo "Importa la imagen DESPUES de instalar k3s: el namespace de containerd" >&2
  echo "que usa Kubernetes lo crea el propio k3s." >&2
  exit 1
fi

echo "=== Importando $(basename "${TARBALL}") en containerd ==="

# 'k3s ctr' habla con el containerd EMBEBIDO de k3s, no con un Docker aparte.
# Importa en el namespace k8s.io, que es donde el kubelet busca las imagenes.
sudo k3s ctr images import "${TARBALL}"

echo
echo "=== Imagenes del componente en este nodo ==="
sudo k3s ctr images ls -q | grep -i reliability-component || {
  echo "AVISO: no aparece ninguna imagen 'reliability-component'." >&2
  echo "Comprueba que el .tar se genero con export-image.ps1." >&2
  exit 1
}

echo
echo "Listo. Repite en los demas nodos."
echo "El manifiesto usa imagePullPolicy: Never, asi que si algun nodo se queda"
echo "sin importar, sus pods fallaran con ErrImageNeverPull y lo veras enseguida."
