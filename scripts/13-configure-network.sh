#!/usr/bin/env bash
#
# Laboratory 8 — Configura la IP estatica de la LAN interna (red host-only).
#
# El autoinstall de Ubuntu deja todas las interfaces en DHCP. La NIC host-only
# no tiene servidor DHCP (se desactivo a proposito, para que las IPs de los
# nodos sean fijas y predecibles en el informe), asi que se configura aqui.
#
#   bash 13-configure-network.sh 192.168.56.10
#
set -euo pipefail

TARGET_IP="${1:-192.168.56.10}"
PREFIX="${PREFIX:-24}"

echo "=== Configurando la LAN interna en ${TARGET_IP}/${PREFIX} ==="

# La interfaz host-only se identifica como "la que NO tiene la ruta por
# defecto". No se puede ir por nombre (enp0s8, enp0s9...): depende del orden de
# enumeracion de PCI. Tampoco por tener o no IP: ambas pueden tener una por DHCP.
DEFAULT_IF="$(ip route show default | awk '{print $5; exit}')"
if [[ -z "${DEFAULT_IF}" ]]; then
  echo "ERROR: no hay ruta por defecto; la NIC NAT no tiene red." >&2
  exit 1
fi

LAN_IF=""
for i in $(ls /sys/class/net | grep -v '^lo$'); do
  [[ "${i}" == "${DEFAULT_IF}" ]] && continue
  # Descartar interfaces virtuales que crea el propio k3s/flannel.
  [[ "${i}" =~ ^(cni|flannel|veth|docker|kube) ]] && continue
  LAN_IF="${i}"; break
done

if [[ -z "${LAN_IF}" ]]; then
  echo "ERROR: no se encontro una segunda interfaz fisica." >&2
  ip -br link >&2
  exit 1
fi

echo "  NIC con salida a internet (NAT) : ${DEFAULT_IF}"
echo "  NIC de la LAN interna           : ${LAN_IF}"

# Netplan avisa si el fichero es legible por todo el mundo.
NETPLAN="/etc/netplan/99-lab8-hostonly.yaml"
sudo tee "${NETPLAN}" >/dev/null <<YAML
# Laboratory 8 — LAN interna entre nodos del cluster k3s.
# Sin gateway ni DNS a proposito: esta red es solo para el trafico entre nodos.
# La salida a internet va por ${DEFAULT_IF} (NAT), que mantiene la ruta por
# defecto. Poner aqui un segundo gateway crearia una ruta por defecto que no
# lleva a ninguna parte.
network:
  version: 2
  ethernets:
    ${LAN_IF}:
      dhcp4: false
      addresses:
        - ${TARGET_IP}/${PREFIX}
YAML
sudo chmod 600 "${NETPLAN}"

echo "  aplicando netplan..."
sudo netplan apply
sleep 2

echo
echo "=== Resultado ==="
ip -br addr show | awk '{printf "  %-12s %-10s %s\n", $1, $2, $3}'
echo
if ip -4 addr show "${LAN_IF}" | grep -q "${TARGET_IP}"; then
  echo "OK: ${LAN_IF} tiene ${TARGET_IP}"
else
  echo "ERROR: ${LAN_IF} no obtuvo ${TARGET_IP}" >&2
  exit 1
fi
echo "Ruta por defecto: $(ip route show default)"
