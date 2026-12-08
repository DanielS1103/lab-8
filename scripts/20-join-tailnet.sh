#!/usr/bin/env bash
#
# Laboratory 8 — §9  Cluster hibrido sobre Tailscale
#
# UN SOLO SCRIPT PARA LOS TRES NODOS. Esto no es casualidad: el enunciado (§9)
# afirma que "el procedimiento de union para una VM remota en la nube es
# identico al usado para la Maquina B; el cluster no distingue entre nodos
# locales y remotos". Usar el mismo script en los tres nodos es precisamente la
# evidencia de esa afirmacion.
#
# USO
#   machine-a (control plane):
#       ROLE=server bash 20-join-tailnet.sh
#
#   machine-b y VM de Azure (workers):
#       ROLE=agent SERVER_TS_IP=100.x.y.z K3S_TOKEN='<token>' bash 20-join-tailnet.sh
#
#   Modo desatendido (util en la VM de Azure, que no tiene navegador):
#       TS_AUTHKEY=tskey-auth-xxxx ROLE=agent ... bash 20-join-tailnet.sh
#
# AVISO IMPORTANTE
#   Este script DESINSTALA el k3s existente, tal como indica §9.2. Eso borra el
#   datastore y con el TODOS los objetos desplegados (Deployment, Service, ...).
#   Hay que volver a aplicar k8s/*.yaml despues. Ver la nota al final.
#
set -euo pipefail

ROLE="${ROLE:-}"
# hostname -s y no hostname: la instalacion desatendida de Ubuntu deja un FQDN
# (machine-a.lab8.local). Usar el FQDN registraria un nodo NUEVO en vez de
# reutilizar el existente, y Tailscale rechaza los puntos en --hostname.
NODE_NAME="${NODE_NAME:-$(hostname -s 2>/dev/null || hostname | cut -d. -f1)}"
SERVER_TS_IP="${SERVER_TS_IP:-}"
K3S_TOKEN="${K3S_TOKEN:-}"
TS_AUTHKEY="${TS_AUTHKEY:-}"

if [[ "${ROLE}" != "server" && "${ROLE}" != "agent" ]]; then
  echo "ERROR: define ROLE=server o ROLE=agent." >&2
  exit 1
fi
if [[ "${ROLE}" == "agent" ]]; then
  [[ -n "${SERVER_TS_IP}" ]] || { echo "ERROR: falta SERVER_TS_IP (IP Tailscale de machine-a)." >&2; exit 1; }
  [[ -n "${K3S_TOKEN}"    ]] || { echo "ERROR: falta K3S_TOKEN (el NUEVO, generado tras reinstalar el server)." >&2; exit 1; }
fi

echo "=== Laboratory 8 — ${NODE_NAME} se une al tailnet como ${ROLE} ==="

# ------------------------------------------------------------ 1. Tailscale ---
echo
echo "[1/4] Tailscale"
if ! command -v tailscale >/dev/null 2>&1; then
  echo "      instalando..."
  curl -fsSL https://tailscale.com/install.sh | sh
else
  echo "      ya instalado"
fi

if ! tailscale status >/dev/null 2>&1; then
  if [[ -n "${TS_AUTHKEY}" ]]; then
    sudo tailscale up --auth-key "${TS_AUTHKEY}" --hostname "${NODE_NAME}"
  else
    echo "      abre en un navegador la URL que aparece a continuacion para autenticar este nodo:"
    sudo tailscale up --hostname "${NODE_NAME}"
  fi
fi

TS_IP="$(tailscale ip -4 | head -n1)"
[[ -n "${TS_IP}" ]] || { echo "ERROR: no se obtuvo IP de Tailscale." >&2; exit 1; }
echo "      IP en el tailnet: ${TS_IP}"

# ------------------------------------------------- 2. Desinstalar k3s previo --
echo
echo "[2/4] Desinstalando k3s previo (§9.2)"
if [[ -x /usr/local/bin/k3s-uninstall.sh ]]; then
  sudo /usr/local/bin/k3s-uninstall.sh
  echo "      server desinstalado"
elif [[ -x /usr/local/bin/k3s-agent-uninstall.sh ]]; then
  sudo /usr/local/bin/k3s-agent-uninstall.sh
  echo "      agent desinstalado"
else
  echo "      no habia instalacion previa"
fi

# --------------------------------------------------- 3. Reinstalar sobre VPN --
echo
echo "[3/4] Instalando k3s sobre el tailnet"

# --flannel-iface=tailscale0 ES EL FLAG QUE EL ENUNCIADO OMITE EN §9.2.
# Sin el, flannel puede levantar el tunel VXLAN sobre la interfaz por defecto
# (la LAN host-only 192.168.56.0/24 o la NIC privada de Azure), que NO es
# alcanzable desde el otro extremo. Los nodos apareceran Ready -porque el
# supervisor habla por 6443, que si va por el tailnet- pero la red pod-a-pod
# entre la nube y las VMs locales estara rota, y el balanceo fallara de forma
# intermitente y dificil de diagnosticar.
# LAN_IP: ademas del SAN de Tailscale se conserva el de la LAN. El enunciado
# solo pone el de Tailscale, y entonces el kubectl de Windows -que entra por
# 192.168.56.10- deja de confiar en el certificado. Cuesta un flag y evita
# quedarse sin forma comoda de operar el cluster.
LAN_IP="${LAN_IP:-$(ip -4 -o addr show 2>/dev/null | awk '$4 ~ /^192[.]168[.]56[.]/ {split($4,a,"/"); print a[1]; exit}')}"

if [[ "${ROLE}" == "server" ]]; then
  curl -sfL https://get.k3s.io | sh -s - server \
    --node-ip "${TS_IP}" \
    --advertise-address "${TS_IP}" \
    --tls-san "${TS_IP}" \
    ${LAN_IP:+--tls-san "${LAN_IP}"} \
    --flannel-iface tailscale0 \
    --node-name "${NODE_NAME}" \
    --write-kubeconfig-mode 644
else
  curl -sfL https://get.k3s.io | sh -s - agent \
    --server "https://${SERVER_TS_IP}:6443" \
    --token "${K3S_TOKEN}" \
    --node-ip "${TS_IP}" \
    --flannel-iface tailscale0 \
    --node-name "${NODE_NAME}"
fi

# ----------------------------------------------------------- 4. Verificacion --
echo
echo "[4/4] Verificacion"
if [[ "${ROLE}" == "server" ]]; then
  for _ in $(seq 1 60); do
    k3s kubectl get node "${NODE_NAME}" 2>/dev/null | grep -qw Ready && break
    sleep 2
  done
  k3s kubectl get nodes -o wide
  echo
  echo "=== NUEVO TOKEN (el anterior ya no sirve: el datastore se recreo) ==="
  sudo cat /var/lib/rancher/k3s/server/node-token
  echo
  cat <<'NOTE'
SIGUIENTE PASO — volver a aplicar los manifiestos.

  La desinstalacion de §9.2 borra el datastore de k3s y con el todos los
  objetos del cluster. El enunciado (§9.4) afirma que "el nuevo nodo se une sin
  ningun cambio en el deployment existente", pero tras el uninstall ya no hay
  deployment: hay que volver a aplicarlo.

  Que esto cueste dos comandos es, en si mismo, una propiedad arquitectural:
  el estado del cluster es declarativo y reconstruible desde el repositorio.

      kubectl apply -f k8s/component-deployment.yaml
      kubectl apply -f k8s/component-service.yaml
NOTE
else
  sudo systemctl status k3s-agent --no-pager -l | head -n 12
  echo
  echo "Verifica desde machine-a:  kubectl get nodes -o wide"
fi
