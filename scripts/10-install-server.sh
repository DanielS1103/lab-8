#!/usr/bin/env bash
#
# Laboratory 8 — §5.2  Instalacion del control plane (machine-a)
#
# Instala k3s en modo server sobre la IP de la red host-only (la "LAN" del lab).
# Ejecutar DENTRO de machine-a.
#
#   bash 10-install-server.sh
#
set -euo pipefail

NODE_IP="${NODE_IP:-192.168.56.10}"
NODE_NAME="${NODE_NAME:-machine-a}"

echo "=== Laboratory 8 — k3s server en ${NODE_NAME} (${NODE_IP}) ==="

# La interfaz host-only se detecta por la IP, no se hardcodea: el nombre
# (enp0s8, enp0s9, ...) depende del orden de enumeracion de PCI.
IFACE="$(ip -o -4 addr show | awk -v ip="${NODE_IP}" '$4 ~ "^"ip"/" {print $2; exit}')"
if [[ -z "${IFACE}" ]]; then
  echo "ERROR: ninguna interfaz tiene la IP ${NODE_IP}." >&2
  echo "Interfaces actuales:" >&2
  ip -o -4 addr show | awk '{printf "  %-10s %s\n", $2, $4}' >&2
  echo "Revisa la configuracion de netplan del adaptador host-only." >&2
  exit 1
fi
echo "Interfaz de la LAN interna: ${IFACE}"

curl -sfL https://get.k3s.io | sh -s - server \
  --node-ip "${NODE_IP}" \
  --advertise-address "${NODE_IP}" \
  --flannel-iface "${IFACE}" \
  --tls-san "${NODE_IP}" \
  --node-name "${NODE_NAME}" \
  --write-kubeconfig-mode 644
#   --flannel-iface      fuerza el tunel VXLAN por la LAN interna y no por la
#                        interfaz NAT, que no es alcanzable entre VMs.
#   --tls-san            mete la IP en el certificado del API server; sin esto
#                        el kubectl de Windows rechaza la conexion.
#   --write-kubeconfig-mode 644  evita tener que usar sudo en cada kubectl.

echo
echo "=== Esperando a que el nodo quede Ready ==="
for _ in $(seq 1 60); do
  if k3s kubectl get node "${NODE_NAME}" 2>/dev/null | grep -qw Ready; then
    break
  fi
  sleep 2
done

k3s kubectl get nodes -o wide

echo
echo "=== TOKEN para unir agentes (§5.2) ==="
sudo cat /var/lib/rancher/k3s/server/node-token
echo
echo "Guardalo: lo necesitan 11-install-agent.sh y 21-join-azure.sh."
