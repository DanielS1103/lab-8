#!/usr/bin/env bash
#
# Laboratory 8 — §8  Evidencia del Hot Spare: continuidad del servicio
#
#   bash availability-monitor.sh [URL] [SEGUNDOS]
#   bash availability-monitor.sh http://192.168.56.10:30080 420
#
# Este es el experimento que de verdad demuestra tolerancia a fallos. El
# enunciado se limita a mirar 'kubectl get pods -w' durante la caida de un
# nodo, lo que muestra la RECUPERACION pero no responde a la pregunta que de
# verdad importa en reliability: żdejo de responder el servicio en algun
# momento?
#
# Se lanza ESTE monitor en una terminal, se tumba el nodo en otra, y al final
# se obtiene el porcentaje de disponibilidad observada y la lista de huecos.
#
# 420 s por defecto porque la reprogramacion con los valores por defecto tarda
# ~5 min 40 s (40 s de node-monitor-grace-period + 300 s de tolerationSeconds).
#
set -uo pipefail

URL="${1:-http://192.168.56.10:30080}"
DURATION="${2:-420}"

echo "=== Monitor de disponibilidad ==="
echo "  destino : ${URL}"
echo "  duracion: ${DURATION}s"
echo "  inicio  : $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
echo
echo "Tumba el nodo AHORA, en otra terminal:  sudo systemctl stop k3s-agent"
echo

total=0; ok=0; ko=0
first_fail=""; last_fail=""
start=$(date +%s)

while (( $(date +%s) - start < DURATION )); do
  ts="$(date -u '+%H:%M:%S')"
  total=$((total + 1))
  if body="$(curl -s --max-time 2 -H 'Connection: close' "${URL}" 2>/dev/null)" && [[ -n "${body}" ]]; then
    ok=$((ok + 1))
    host="$(printf '%s' "${body}" | sed -n 's/.*"host"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    node="$(printf '%s' "${body}" | sed -n 's/.*"node"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    printf '%s  OK    %-42s %s\n' "${ts}" "${host}" "${node}"
  else
    ko=$((ko + 1))
    [[ -z "${first_fail}" ]] && first_fail="${ts}"
    last_fail="${ts}"
    printf '%s  FALLO\n' "${ts}"
  fi
  sleep 1
done

echo
echo "=== Resultado ==="
echo "  intentos      : ${total}"
echo "  exitosos      : ${ok}"
echo "  fallidos      : ${ko}"
if (( total > 0 )); then
  awk -v o="${ok}" -v t="${total}" 'BEGIN { printf "  disponibilidad: %.2f%%\n", (o/t)*100 }'
fi
if [[ -n "${first_fail}" ]]; then
  echo "  primer fallo  : ${first_fail}"
  echo "  ultimo fallo  : ${last_fail}"
else
  echo "  SIN INTERRUPCION: el servicio respondio durante toda la caida del nodo."
  echo "  Esto es exactamente el Hot Spare: las replicas supervivientes ya estaban"
  echo "  calientes y sirviendo, no hubo arranque en frio."
fi
