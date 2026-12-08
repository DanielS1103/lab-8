#!/usr/bin/env bash
#
# Laboratory 8 — Preparacion del clon (machine-b)
#
# PASO CRITICO. Un clon de VirtualBox es una copia byte a byte del disco, asi
# que hereda el hostname Y el /etc/machine-id del original. Dos nodos con el
# mismo machine-id hacen que kubelet pelee por el registro del nodo: el cluster
# muestra un solo nodo que parpadea, o pods que desaparecen sin explicacion.
#
# Ejecutar DENTRO de machine-b, ANTES de 11-install-agent.sh.
#
#   bash 12-prepare-clone.sh
#
set -euo pipefail

NEW_HOSTNAME="${NEW_HOSTNAME:-machine-b}"
NEW_IP="${NEW_IP:-192.168.56.11}"
OLD_IP="${OLD_IP:-192.168.56.10}"

echo "=== Preparando clon: ${NEW_HOSTNAME} / ${NEW_IP} ==="

# 1. Hostname ----------------------------------------------------------------
echo "[1/5] hostname -> ${NEW_HOSTNAME}"
sudo hostnamectl set-hostname "${NEW_HOSTNAME}"
sudo sed -i "s/\b127\.0\.1\.1\s\+.*/127.0.1.1\t${NEW_HOSTNAME}/" /etc/hosts || true

# 2. machine-id --------------------------------------------------------------
echo "[2/5] regenerando /etc/machine-id"
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id
sudo systemd-machine-id-setup
sudo ln -sf /etc/machine-id /var/lib/dbus/machine-id
echo "      nuevo machine-id: $(cat /etc/machine-id)"

# 3. Claves de host de SSH ----------------------------------------------------
# El clon tambien hereda /etc/ssh/ssh_host_*: dos maquinas distintas que se
# presentan con la misma identidad criptografica. Se regeneran.
echo "[3/5] regenerando claves de host de SSH"
sudo rm -f /etc/ssh/ssh_host_*
sudo ssh-keygen -A
sudo systemctl restart ssh

# 4. IP estatica de la LAN interna -------------------------------------------
echo "[4/5] netplan: ${OLD_IP} -> ${NEW_IP}"
NETPLAN_FILE="$(sudo grep -rl "${OLD_IP}" /etc/netplan/ 2>/dev/null | head -n1 || true)"
if [[ -n "${NETPLAN_FILE}" ]]; then
  sudo cp "${NETPLAN_FILE}" "${NETPLAN_FILE}.bak"
  sudo sed -i "s#${OLD_IP}#${NEW_IP}#g" "${NETPLAN_FILE}"
  sudo netplan apply
  echo "      actualizado ${NETPLAN_FILE} (backup en .bak)"
else
  echo "      AVISO: no se encontro ${OLD_IP} en /etc/netplan/." >&2
  echo "      Edita la IP a mano y vuelve a ejecutar 'sudo netplan apply'." >&2
fi

# 5. Limpieza de k3s heredado -------------------------------------------------
# Si machine-a ya tenia k3s instalado cuando se clono, el clon arrastra una
# copia del control plane entera. Hay que borrarla antes de unirlo como agente.
echo "[5/5] limpiando instalacion de k3s heredada (si existe)"
if [[ -x /usr/local/bin/k3s-uninstall.sh ]]; then
  echo "      se detecto un k3s server heredado; desinstalando"
  sudo /usr/local/bin/k3s-uninstall.sh
elif [[ -x /usr/local/bin/k3s-agent-uninstall.sh ]]; then
  sudo /usr/local/bin/k3s-agent-uninstall.sh
else
  echo "      nada que limpiar"
fi

echo
echo "=== Listo. Verificacion: ==="
echo "  hostname   : $(hostname)"
echo "  machine-id : $(cat /etc/machine-id)"
ip -o -4 addr show | awk '{printf "  %-10s %s\n", $2, $4}'
echo
echo "REINICIA la VM (sudo reboot) y despues ejecuta 11-install-agent.sh."
