#!/usr/bin/env bash
#
# Laboratory 8 — Verificacion REAL de la red de pods entre nodos
#
#   bash 32-verify-pod-network.sh
#
# ============================================================================
# POR QUE HACE FALTA ESTA PRUEBA
# ============================================================================
# Despues de migrar flannel a tailscale0, 'kubectl get nodes' dira Ready en los
# tres nodos aunque la red de pods este rota. El estado Ready solo prueba que
# el kubelet habla con el apiserver por el puerto 6443; no dice nada del tunel
# VXLAN por el que viajan los paquetes entre pods.
#
# Y hay un modo de fallo peor que "roto": el fallo por MTU, que es SILENCIOSO Y
# PARCIAL. tailscale0 tiene MTU 1280; flannel encapsula en VXLAN y resta 50, asi
# que la MTU efectiva de los pods debe quedar en ~1230. Si flannel no detecta
# bien la interfaz y se queda en 1450, los paquetes grandes se descartan y los
# pequenos pasan. El sintoma es desconcertante: 'curl' a una respuesta JSON
# corta funciona perfectamente, el health check pasa, y en cambio cualquier
# transferencia grande se queda colgada.
#
# Por eso esta prueba NO se conforma con un ping: hace una transferencia TCP de
# 1 MB entre pods de nodos distintos, que es lo unico que destapa ese fallo.
# ============================================================================
set -uo pipefail

KC="${KC:-kubectl}"
SIZE_KB="${SIZE_KB:-1024}"
PORT=9999

# Git Bash / MSYS traduce cualquier argumento que PAREZCA una ruta Unix antes de
# pasarlo a un ejecutable nativo de Windows. Como kubectl.exe lo es, un
# 'kubectl exec pod -- cat /sys/class/net/eth0/mtu' llega al contenedor como
# 'cat D:/Git/sys/class/net/eth0/mtu'. El contenedor es Linux y el fichero no
# existe, asi que el error aparenta ser del pod y no de la consola. Lo mismo
# habria pasado con /tmp/recv mas abajo. Estas dos variables lo desactivan y no
# tienen ningun efecto cuando el script corre en Linux de verdad.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'

command -v ${KC} >/dev/null 2>&1 || { echo "ERROR: no se encontro ${KC}" >&2; exit 1; }

NODES=$(${KC} get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
[[ -n "${NODES}" ]] || { echo "ERROR: no se obtuvieron nodos." >&2; exit 1; }

echo "=== Verificacion de la red de pods ==="
echo "Nodos: $(echo ${NODES} | tr '\n' ' ')"
echo

cleanup() {
  echo
  echo "limpiando pods de prueba..."
  for n in ${NODES}; do
    ${KC} delete pod "net-probe-${n}" --ignore-not-found --wait=false >/dev/null 2>&1
  done
}
trap cleanup EXIT

# ------------------------------------------------- 1. Un pod en cada nodo ----
echo "[1/4] Creando un pod de prueba en cada nodo"
for n in ${NODES}; do
  ${KC} delete pod "net-probe-${n}" --ignore-not-found >/dev/null 2>&1
  cat <<EOF | ${KC} apply -f - >/dev/null
apiVersion: v1
kind: Pod
metadata:
  name: net-probe-${n}
  labels: { app: net-probe }
spec:
  nodeName: ${n}
  tolerations:
    - operator: Exists
  containers:
    - name: probe
      image: busybox:1.36
      command: ["sh", "-c", "sleep 3600"]
      resources:
        requests: { cpu: 10m, memory: 16Mi }
  restartPolicy: Never
EOF
  echo "      net-probe-${n}"
done

echo "      esperando a que esten listos..."
for n in ${NODES}; do
  ${KC} wait --for=condition=Ready "pod/net-probe-${n}" --timeout=180s >/dev/null 2>&1 \
    || { echo "ERROR: net-probe-${n} no arranco." >&2; ${KC} describe pod "net-probe-${n}" | tail -20; exit 1; }
done
echo "      todos listos"

# ------------------------------------------------------------- 2. MTU -------
echo
echo "[2/4] MTU efectiva dentro de cada pod"
echo "      (esperado ~1230 con flannel VXLAN sobre tailscale0: 1280 - 50)"
MTU_BAD=0
for n in ${NODES}; do
  M=$(${KC} exec "net-probe-${n}" -- ip link show eth0 2>/dev/null | sed -n 's/.* mtu \([0-9]*\) .*/\1/p' | head -n1 | tr -d '\r')
  printf '      %-14s eth0 MTU = %s\n' "${n}" "${M:-?}"
  [[ "${M}" =~ ^[0-9]+$ ]] || MTU_BAD=1
done

# Todas las MTU deben COINCIDIR. Una discrepancia entre nodos es la firma del
# fallo: el lado con la MTU mayor emite paquetes que el otro no puede recibir.
UNIQ=$(for n in ${NODES}; do ${KC} exec "net-probe-${n}" -- ip link show eth0 2>/dev/null | sed -n 's/.* mtu \([0-9]*\) .*/\1/p' | head -n1 | tr -d '\r'; done | sort -u | wc -l)
if [[ "${UNIQ}" -ne 1 ]]; then
  echo "      AVISO: las MTU NO coinciden entre nodos. Es la causa tipica de"
  echo "             'funciona con respuestas pequenas y se cuelga con grandes'."
  MTU_BAD=1
else
  echo "      OK: la MTU es la misma en todos los nodos"
fi

# ------------------------------------------------- 3. Conectividad basica ----
echo
echo "[3/4] Conectividad pod a pod (ping entre todos los pares)"
declare -A IPS
for n in ${NODES}; do
  IPS[$n]=$(${KC} get pod "net-probe-${n}" -o jsonpath='{.status.podIP}')
  printf '      %-14s pod IP = %s\n' "${n}" "${IPS[$n]}"
done

PING_FAIL=0
for src in ${NODES}; do
  for dst in ${NODES}; do
    [[ "${src}" == "${dst}" ]] && continue
    if ${KC} exec "net-probe-${src}" -- ping -c 2 -W 3 "${IPS[$dst]}" >/dev/null 2>&1; then
      printf '      %-14s -> %-14s OK\n' "${src}" "${dst}"
    else
      printf '      %-14s -> %-14s FALLO\n' "${src}" "${dst}"
      PING_FAIL=1
    fi
  done
done

# --------------------------------- 4. Transferencia grande (prueba de MTU) ---
echo
echo "[4/4] Transferencia TCP de ${SIZE_KB} KB entre nodos distintos"
echo "      (esta es la prueba que destapa un fallo de MTU; el ping no lo hace)"
EXPECT=$(( SIZE_KB * 1024 ))
XFER_FAIL=0

for dst in ${NODES}; do
  for src in ${NODES}; do
    [[ "${src}" == "${dst}" ]] && continue

    # El receptor se lanza en segundo plano DESDE AQUI, no dentro del pod.
    # "kubectl exec" no retorna mientras un proceso hijo mantenga abiertos los
    # descriptores de la sesion, asi que un "nc -l ... &" dentro del contenedor
    # deja el exec colgado indefinidamente. Backgroundear el propio kubectl exec
    # evita el problema por completo.
    ${KC} exec "net-probe-${dst}" -- sh -c "rm -f /tmp/recv; nc -l -p ${PORT} > /tmp/recv" >/dev/null 2>&1 &
    LPID=$!
    sleep 3

    ${KC} exec "net-probe-${src}" -- sh -c \
      "dd if=/dev/zero bs=1024 count=${SIZE_KB} 2>/dev/null | nc -w 20 ${IPS[$dst]} ${PORT}" >/dev/null 2>&1
    sleep 3
    kill ${LPID} >/dev/null 2>&1; wait ${LPID} 2>/dev/null

    GOT=$(${KC} exec "net-probe-${dst}" -- sh -c "wc -c < /tmp/recv 2>/dev/null || echo 0" | tr -d ' \r')

    if [[ "${GOT}" == "${EXPECT}" ]]; then
      printf '      %-14s -> %-14s %s bytes  OK\n' "${src}" "${dst}" "${GOT}"
    else
      printf '      %-14s -> %-14s %s de %s bytes  FALLO\n' "${src}" "${dst}" "${GOT}" "${EXPECT}"
      XFER_FAIL=1
    fi
  done
done

# ------------------------------------------------------------- Veredicto ----
echo
echo "=== Veredicto ==="
if [[ "${PING_FAIL}" -eq 0 && "${XFER_FAIL}" -eq 0 && "${MTU_BAD}" -eq 0 ]]; then
  echo "  RED DE PODS CORRECTA entre todos los nodos, incluidos los paquetes grandes."
  echo "  El plano de datos del cluster atraviesa la VPN de extremo a extremo."
  exit 0
fi
[[ "${PING_FAIL}" -ne 0 ]] && echo "  FALLO: hay pares de pods que no se alcanzan (revisa --flannel-iface)."
[[ "${XFER_FAIL}" -ne 0 ]] && echo "  FALLO: el ping pasa pero las transferencias grandes no. Es un problema de MTU."
[[ "${MTU_BAD}"   -ne 0 ]] && echo "  FALLO: MTU incoherente o no legible."
exit 1
