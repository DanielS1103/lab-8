#!/usr/bin/env bash
#
# Laboratory 8 — §5.3  Union del worker al cluster (machine-b)
#
# Ejecutar DENTRO de machine-b, DESPUES de 12-prepare-clone.sh y un reinicio.
#
#   K3S_TOKEN='<token de machine-a>' bash 11-install-agent.sh
#
set -euo pipefail

SERVER_IP="${SERVER_IP:-192.168.56.10}"
NODE_IP="${NODE_IP:-192.168.56.11}"
NODE_NAME="${NODE_NAME:-machine-b}"
K3S_TOKEN="${K3S_TOKEN:-}"

if [[ -z "${K3S_TOKEN}" ]]; then
  echo "ERROR: falta K3S_TOKEN." >&2
  echo "Obtenlo en machine-a con:" >&2
  echo "  sudo cat /var/lib/rancher/k3s/server/node-token" >&2
  exit 1
fi

echo "=== Laboratory 8 — k3s agent en ${NODE_NAME} (${NODE_IP}) ==="

# Chequeo previo: el hostname debe ser unico (requisito de k3s).
# Se compara el nombre CORTO: la instalacion desatendida de VirtualBox exige un
# FQDN (machine-a.lab8.local), asi que 'hostname' puede devolver el nombre
# completo y una comparacion literal fallaria aunque todo este bien.
SHORT_HOSTNAME="$(hostname -s 2>/dev/null || hostname | cut -d. -f1)"
if [[ "${SHORT_HOSTNAME}" != "${NODE_NAME}" ]]; then
  echo "ERROR: el hostname corto es '${SHORT_HOSTNAME}' y se esperaba '${NODE_NAME}'." >&2
  echo "Ejecuta primero 12-prepare-clone.sh." >&2
  exit 1
fi

IFACE="$(ip -o -4 addr show | awk -v ip="${NODE_IP}" '$4 ~ "^"ip"/" {print $2; exit}')"
if [[ -z "${IFACE}" ]]; then
  echo "ERROR: ninguna interfaz tiene la IP ${NODE_IP}." >&2
  ip -o -4 addr show | awk '{printf "  %-10s %s\n", $2, $4}' >&2
  exit 1
fi
echo "Interfaz de la LAN interna: ${IFACE}"

echo "Comprobando alcance del control plane en ${SERVER_IP}:6443 ..."
if ! timeout 5 bash -c "</dev/tcp/${SERVER_IP}/6443" 2>/dev/null; then
  echo "ERROR: no se alcanza ${SERVER_IP}:6443." >&2
  echo "Verifica que machine-a este encendida y que ambas VMs esten en la misma red host-only." >&2
  exit 1
fi
echo "  alcanzable"

curl -sfL https://get.k3s.io | sh -s - agent \
  --server "https://${SERVER_IP}:6443" \
  --token "${K3S_TOKEN}" \
  --node-ip "${NODE_IP}" \
  --flannel-iface "${IFACE}" \
  --node-name "${NODE_NAME}"

echo
echo "=== Agente instalado ==="
sudo systemctl status k3s-agent --no-pager -l | head -n 12
echo
echo "Verifica DESDE machine-a (o desde Windows):  kubectl get nodes -o wide"
