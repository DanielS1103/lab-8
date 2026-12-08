#!/usr/bin/env bash
#
# Laboratory 8 — §9  Cluster hibrido sobre Tailscale, SIN destruir el cluster
#
# ============================================================================
# POR QUE ESTE SCRIPT EXISTE, SI YA ESTA 20-join-tailnet.sh
# ============================================================================
# El enunciado (§9.2) manda ejecutar k3s-uninstall.sh y reinstalar k3s sobre
# las IPs de Tailscale. Eso borra /var/lib/rancher/k3s y con el TODO el estado
# del cluster: Deployment, Service, ReplicaSets, Secrets. Acto seguido §9.4
# afirma que "el nuevo nodo se une sin ningun cambio en el deployment
# existente", lo cual es imposible porque ya no hay deployment.
#
# La desinstalacion es innecesaria. Volver a ejecutar el instalador de k3s con
# flags distintos reescribe la unidad de systemd y reinicia el servicio SIN
# tocar el datastore: es el procedimiento normal para cambiar la configuracion
# de un k3s existente. Este script hace eso.
#
# 20-join-tailnet.sh se conserva como el camino literal del enunciado y como
# plan B si esta migracion en caliente fallara.
#
# ============================================================================
# QUE CAMBIA Y QUE NO
# ============================================================================
# Hay DOS planos de red y el enunciado los trata como uno solo:
#
#   plano de control (kubelet <-> apiserver)  lo rigen --node-ip / --server
#   plano de datos   (pod <-> pod)            lo rige  --flannel-iface
#
# Solo el plano de DATOS necesita pasar por la VPN, porque es el unico que
# tiene que cruzar entre la LAN y la nube. Por eso:
#
#   - machine-a y machine-b CONSERVAN su node-ip de la LAN. Siguen hablandose
#     por cable, que es mas rapido, y el kubeconfig de Windows sigue valido
#     sin tocar nada.
#   - A machine-a solo se le ANADE un --tls-san con su IP de Tailscale, que es
#     lo que permite al nodo de Azure hablar con el apiserver.
#   - Los TRES nodos pasan flannel a tailscale0. Ese es el flag que el
#     enunciado omite en §9.2 y sin el la red de pods entre nube y LAN no
#     funciona, aunque los nodos aparezcan Ready.
#
# ============================================================================
# USO
# ============================================================================
#   machine-a:   ROLE=server TS_AUTHKEY=tskey-auth-xxx bash 31-join-tailnet-inplace.sh
#   machine-b:   ROLE=agent  TS_AUTHKEY=tskey-auth-xxx bash 31-join-tailnet-inplace.sh
#   VM Azure:    ROLE=cloud  TS_AUTHKEY=tskey-auth-xxx \
#                SERVER_TS_IP=100.x.y.z K3S_TOKEN='K10...' \
#                bash 31-join-tailnet-inplace.sh
#
# TS_AUTHKEY es opcional: sin el, 'tailscale up' imprime una URL que hay que
# abrir en un navegador. Con VMs headless la clave es mucho mas comoda.
#
set -euo pipefail

ROLE="${ROLE:-}"
NODE_NAME="${NODE_NAME:-$(hostname -s 2>/dev/null || hostname | cut -d. -f1)}"
TS_AUTHKEY="${TS_AUTHKEY:-}"
SERVER_TS_IP="${SERVER_TS_IP:-}"
K3S_TOKEN="${K3S_TOKEN:-}"
LAN_IP="${LAN_IP:-}"

case "${ROLE}" in
  server|agent|cloud) ;;
  *) echo "ERROR: define ROLE=server | agent | cloud" >&2; exit 1 ;;
esac

if [[ "${ROLE}" == "cloud" ]]; then
  [[ -n "${SERVER_TS_IP}" ]] || { echo "ERROR: falta SERVER_TS_IP (IP Tailscale de machine-a)." >&2; exit 1; }
  [[ -n "${K3S_TOKEN}"    ]] || { echo "ERROR: falta K3S_TOKEN." >&2; exit 1; }
fi

echo "=== Laboratory 8 — ${NODE_NAME} se une al tailnet (ROLE=${ROLE}) ==="

# ------------------------------------------------------------ 1. Tailscale ---
echo
echo "[1/5] Tailscale"
if ! command -v tailscale >/dev/null 2>&1; then
  echo "      instalando..."
  curl -fsSL https://tailscale.com/install.sh | sh >/dev/null
  echo "      instalado"
else
  echo "      ya instalado"
fi

if ! tailscale status >/dev/null 2>&1; then
  if [[ -n "${TS_AUTHKEY}" ]]; then
    sudo tailscale up --auth-key "${TS_AUTHKEY}" --hostname "${NODE_NAME}" --accept-dns=false
  else
    echo "      abre en un navegador la URL que aparece a continuacion:"
    sudo tailscale up --hostname "${NODE_NAME}" --accept-dns=false
  fi
else
  echo "      ya autenticado"
fi

# --accept-dns=false a proposito: dejar que Tailscale reescriba /etc/resolv.conf
# en un nodo de Kubernetes es una fuente clasica de roturas de DNS, porque
# compite con la configuracion que kubelet propaga a los pods.

TS_IP="$(tailscale ip -4 | head -n1)"
[[ -n "${TS_IP}" ]] || { echo "ERROR: no se obtuvo IP de Tailscale." >&2; exit 1; }
echo "      IP en el tailnet : ${TS_IP}"
echo "      MTU de tailscale0: $(cat /sys/class/net/tailscale0/mtu 2>/dev/null || echo '?')"

# ------------------------------------------------- 2. Datos de la instalacion -
echo
echo "[2/5] Configuracion actual de k3s"

if [[ "${ROLE}" != "cloud" ]]; then
  if [[ "${ROLE}" == "agent" ]]; then
    UNIT="/etc/systemd/system/k3s-agent.service"
  else
    UNIT="/etc/systemd/system/k3s.service"
  fi
  [[ -f "${UNIT}" ]] || { echo "ERROR: no hay un k3s instalado (${UNIT} no existe)." >&2; exit 1; }

  # Se extraen los valores vigentes de la unidad en vez de darlos por supuesto:
  # si alguien cambio una IP a mano, este script no la pisa.
  #
  # '|| true' y los respaldos de abajo NO son paranoia: si una ejecucion previa
  # dejo la unidad sin flags, el grep no encuentra nada, y con 'set -o pipefail'
  # eso aborta el script en el peor momento posible -con k3s ya parado-. El
  # script tiene que poder reparar ese estado, no atascarse en el.
  get_flag() { grep -A1 "'--${1}'" "${UNIT}" 2>/dev/null | tail -n1 | tr -d " \t\\\\'" || true ; }

  CUR_NODE_IP="${LAN_IP:-$(get_flag node-ip)}"
  if [[ -z "${CUR_NODE_IP}" || "${CUR_NODE_IP}" == "server" || "${CUR_NODE_IP}" == "agent" ]]; then
    # Respaldo: la direccion de la LAN interna del laboratorio.
    CUR_NODE_IP="$(ip -4 -o addr show | awk '$4 ~ /^192[.]168[.]56[.]/ {split($4,a,"/"); print a[1]; exit}')"
    echo "      node-ip no estaba en la unidad; detectado de la LAN: ${CUR_NODE_IP}"
  fi
  [[ -n "${CUR_NODE_IP}" ]] || { echo "ERROR: no se pudo determinar el node-ip. Pasalo con LAN_IP=..." >&2; exit 1; }
  echo "      node-ip        : ${CUR_NODE_IP}  (se conserva: el plano de control local sigue por la LAN)"

  if [[ "${ROLE}" == "agent" ]]; then
    CUR_SERVER="$(get_flag server)"
    CUR_TOKEN="$(get_flag token)"
    [[ -n "${CUR_SERVER}" ]] || CUR_SERVER="${SERVER_URL:-https://192.168.56.10:6443}"
    if [[ -z "${CUR_TOKEN}" ]]; then
      CUR_TOKEN="${K3S_TOKEN:-$(sudo sed -n "s/^K3S_TOKEN='\\(.*\\)'$/\\1/p" /etc/systemd/system/k3s-agent.service.env 2>/dev/null || true)}"
    fi
    [[ -n "${CUR_TOKEN}" ]] || { echo "ERROR: no se pudo determinar el token. Pasalo con K3S_TOKEN=..." >&2; exit 1; }
    echo "      server         : ${CUR_SERVER}"
  fi
fi

# --------------------------------------- 3. Certificado del apiserver (SAN) --
if [[ "${ROLE}" == "server" ]]; then
  echo
  echo "[3/5] Preparando la regeneracion del certificado del apiserver"
  # Anadir un --tls-san y reiniciar NO basta: el certificado de servicio lo
  # gestiona dynamiclistener, que lo cachea en dynamic-cert.json y en el secreto
  # kube-system/k3s-serving. Si no se borran, k3s sigue presentando el
  # certificado viejo y el agente de Azure falla con
  # "x509: certificate is valid for 192.168.56.10, not 100.x.y.z".
  sudo systemctl stop k3s
  sudo rm -f /var/lib/rancher/k3s/server/tls/dynamic-cert.json
  echo "      dynamic-cert.json eliminado"
else
  echo
  echo "[3/5] (no aplica a este rol)"
fi

# ------------------------------------------------ 4. Reconfigurar / instalar --
echo
echo "[4/5] Reconfigurando k3s sobre tailscale0"
echo "      (se reejecuta el instalador: reescribe la unidad y reinicia."
echo "       NO se desinstala nada, asi que el datastore sobrevive)"

case "${ROLE}" in
  server)
    # --advertise-address DEBE ser la IP del tailnet, aunque --node-ip siga
    # siendo la de la LAN. No es simetria estetica: es un requisito.
    #
    # El agente remoto se conecta la primera vez a la direccion que le damos
    # en --server, se registra, y el nodo aparece Ready. Pero acto seguido el
    # servidor le comunica donde esta el apiserver -y eso sale de
    # --advertise-address- y el agente abre ahi su tunel de supervisor
    # (wss://.../v1-k3s/connect). Si ahi va la IP de LAN, el nodo de la nube
    # intenta alcanzar 192.168.56.10 y agota el tiempo de espera para siempre.
    #
    # El sintoma es enganoso: el nodo sale Ready, la red de pods funciona y el
    # balanceo reparte bien, pero "kubectl exec" y "kubectl logs" contra ese
    # nodo fallan con 502 Bad Gateway, y el servidor registra
    # "failed to find Session for client <nodo>". Parece un problema de
    # certificados o permisos, y es de enrutado del tunel.
    curl -sfL https://get.k3s.io | INSTALL_K3S_SKIP_DOWNLOAD=true sh -s - server \
      --node-ip "${CUR_NODE_IP}" \
      --advertise-address "${TS_IP}" \
      --tls-san "${CUR_NODE_IP}" \
      --tls-san "${TS_IP}" \
      --flannel-iface tailscale0 \
      --node-name "${NODE_NAME}" \
      --write-kubeconfig-mode 644
    ;;
  agent)
    curl -sfL https://get.k3s.io | INSTALL_K3S_SKIP_DOWNLOAD=true sh -s - agent \
      --server "${CUR_SERVER}" \
      --token "${CUR_TOKEN}" \
      --node-ip "${CUR_NODE_IP}" \
      --flannel-iface tailscale0 \
      --node-name "${NODE_NAME}"
    ;;
  cloud)
    # Instalacion nueva. Este nodo no tiene LAN: su unica direccion de cluster
    # es la del tailnet, y alcanza el apiserver por ella.
    curl -sfL https://get.k3s.io | sh -s - agent \
      --server "https://${SERVER_TS_IP}:6443" \
      --token "${K3S_TOKEN}" \
      --node-ip "${TS_IP}" \
      --flannel-iface tailscale0 \
      --node-name "${NODE_NAME}"
    ;;
esac

# ------------------------------------------------------------ 5. Verificar ---
echo
echo "[5/5] Verificacion"

if [[ "${ROLE}" == "server" ]]; then
  for _ in $(seq 1 60); do
    sudo k3s kubectl get --raw /readyz >/dev/null 2>&1 && break
    sleep 2
  done
  # El secreto cacheado se borra DESPUES de que el apiserver este arriba, y se
  # reinicia para que dynamiclistener lo regenere con los dos SAN.
  sudo k3s kubectl -n kube-system delete secret k3s-serving --ignore-not-found
  sudo systemctl restart k3s
  for _ in $(seq 1 60); do
    sudo k3s kubectl get --raw /readyz >/dev/null 2>&1 && break
    sleep 2
  done

  echo
  echo "      SAN del certificado que presenta el apiserver en ${TS_IP}:6443"
  echo | openssl s_client -connect "${TS_IP}:6443" 2>/dev/null \
    | openssl x509 -noout -text 2>/dev/null \
    | grep -A1 "Subject Alternative Name" | tail -n1 | sed 's/^/        /'

  echo
  echo "      === EL CLUSTER SOBREVIVIO A LA MIGRACION ==="
  sudo k3s kubectl get nodes -o wide
  echo
  sudo k3s kubectl get deployment,service -o wide
  echo
  echo "      === TOKEN para unir el nodo de la nube ==="
  sudo cat /var/lib/rancher/k3s/server/node-token
else
  SVC="k3s-agent"
  sudo systemctl is-active "${SVC}" || true
fi

echo
echo "      interfaz de flannel:"
ip -o link show flannel.1 2>/dev/null | sed 's/^/        /' || echo "        flannel.1 todavia no existe (aparece unos segundos despues)"
echo
echo "IP de este nodo en el tailnet: ${TS_IP}"
