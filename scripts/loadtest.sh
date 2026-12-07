#!/usr/bin/env bash
#
# Laboratory 8 — §7.1  Evidencia del Internal Load Balancing
#
#   bash loadtest.sh [URL] [N_PETICIONES]
#   bash loadtest.sh http://192.168.56.10:30080 40
#
# POR QUE 40 PETICIONES Y NO 10
# El enunciado (§7.1) manda 10 peticiones y afirma que "cada respuesta deberia
# mostrar un hostname distinto", describiendo el reparto como round-robin.
# Eso no es exacto: kube-proxy en modo iptables -el modo por defecto de k3s-
# implementa el balanceo con reglas 'statistic mode random probability', es
# decir seleccion ALEATORIA independiente por conexion. El round-robin estricto
# solo existe en modo IPVS.
#
# Consecuencia practica: con 10 peticiones sobre 4 pods es muy probable repetir
# pod y no ver los 4, lo que pareceria un fallo del balanceador sin serlo. La
# evidencia estadisticamente honesta es un CONTEO sobre varias decenas de
# peticiones, que debe tender al reparto uniforme (~N/4 cada uno).
#
set -uo pipefail

URL="${1:-http://192.168.56.10:30080}"
N="${2:-40}"

command -v curl >/dev/null 2>&1 || { echo "ERROR: hace falta curl." >&2; exit 1; }

echo "=== Load test: ${N} peticiones a ${URL} ==="
echo

TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

fail=0
for i in $(seq 1 "${N}"); do
  # Cada curl abre una conexion nueva: con keep-alive se reutilizaria la misma
  # entrada de conntrack y se golpearia siempre el mismo pod, lo que invalidaria
  # la medicion del balanceo.
  if body="$(curl -s --max-time 5 -H 'Connection: close' "${URL}")"; then
    host="$(printf '%s' "${body}" | sed -n 's/.*"host"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    node="$(printf '%s' "${body}" | sed -n 's/.*"node"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    if [[ -n "${host}" ]]; then
      printf '%s\t%s\n' "${host}" "${node:-?}" >> "${TMP}"
      printf '%3d  %-42s %s\n' "${i}" "${host}" "${node:-?}"
    else
      fail=$((fail + 1)); printf '%3d  respuesta no parseable: %s\n' "${i}" "${body}"
    fi
  else
    fail=$((fail + 1)); printf '%3d  SIN RESPUESTA\n' "${i}"
  fi
done

ok=$(wc -l < "${TMP}" | tr -d ' ')

echo
echo "=== Reparto por POD (evidencia de Replication + Load Balancing) ==="
cut -f1 "${TMP}" | sort | uniq -c | sort -rn | awk '{printf "  %4d  %s\n", $1, $2}'

echo
echo "=== Reparto por NODO (evidencia de Hot Spare entre nodos) ==="
cut -f2 "${TMP}" | sort | uniq -c | sort -rn | awk '{printf "  %4d  %s\n", $1, $2}'

pods=$(cut -f1 "${TMP}" | sort -u | wc -l | tr -d ' ')
nodes=$(cut -f2 "${TMP}" | sort -u | wc -l | tr -d ' ')

echo
echo "=== Resumen ==="
echo "  peticiones OK   : ${ok}/${N}"
echo "  fallidas        : ${fail}"
echo "  pods distintos  : ${pods}"
echo "  nodos distintos : ${nodes}"
echo "  esperado por pod: ~$(( N / (pods > 0 ? pods : 1) )) (reparto aleatorio, no exacto)"
