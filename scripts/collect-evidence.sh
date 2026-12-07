#!/usr/bin/env bash
#
# Laboratory 8 — §10.2  Captura de evidencia
#
#   bash collect-evidence.sh [ETIQUETA]
#   bash collect-evidence.sh fase1-lan
#   bash collect-evidence.sh fase2-hibrido
#
# Vuelca el estado completo del cluster a docs/evidence/<timestamp>-<etiqueta>/
# para poder citarlo literalmente en el informe. Cada comando va a su propio
# fichero y ademas se genera un 00-RESUMEN.md listo para pegar en el README.
#
set -uo pipefail

LABEL="${1:-sin-etiqueta}"
STAMP="$(date -u '+%Y%m%d-%H%M%SZ')"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${SCRIPT_DIR}/../docs/evidence/${STAMP}-${LABEL}"
mkdir -p "${OUT_DIR}"

# k3s instala su propio kubectl; desde Windows o con kubeconfig exportado se
# usa el kubectl del sistema.
if command -v kubectl >/dev/null 2>&1; then
  KC="kubectl"
elif command -v k3s >/dev/null 2>&1; then
  KC="k3s kubectl"
else
  echo "ERROR: no se encontro ni kubectl ni k3s." >&2
  exit 1
fi

echo "=== Capturando evidencia -> ${OUT_DIR} ==="
echo "    cliente: ${KC}"
echo

run() {
  local file="$1"; shift
  local desc="$1"; shift
  echo "  [${file}] ${desc}"
  {
    echo "\$ $*"
    echo
    "$@" 2>&1
  } > "${OUT_DIR}/${file}"
}

run 01-nodes.txt        "nodos del cluster (§5.4 / §9.4)"   ${KC} get nodes -o wide
run 02-pods.txt         "distribucion de pods (§6.3)"        ${KC} get pods -o wide
run 03-endpoints.txt    "pool del load balancer (§6.3)"      ${KC} get endpoints component-service
run 04-endpointslices.txt "EndpointSlices (API moderna)"     ${KC} get endpointslices -l kubernetes.io/service-name=component-service -o wide
run 05-services.txt     "Service: ClusterIP y NodePort"      ${KC} get svc -o wide
run 06-deployment.txt   "estado del Deployment (§10.2)"      ${KC} describe deployment component-deployment
run 07-replicaset.txt   "ReplicaSet: deseado vs real"        ${KC} get replicaset -o wide
run 08-events.txt       "eventos ordenados (§8.2)"           ${KC} get events --sort-by=.lastTimestamp
run 09-pods-tabla.txt   "pods en detalle (nodeName, IPs)"    ${KC} get pods -o custom-columns=NAME:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,POD_IP:.status.podIP,READY:.status.containerStatuses[0].ready
run 10-nodes-detail.txt "etiquetas y taints de los nodos"    ${KC} get nodes -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type,INTERNAL-IP:.status.addresses[0].address,TAINTS:.spec.taints

# --- Service Discovery: resolucion DNS desde dentro del cluster (§7.2) -------
echo "  [11-dns.txt] service discovery via CoreDNS (§7.2)"
{
  echo "\$ ${KC} run dns-probe --image=busybox:1.36 --restart=Never --rm -it -- nslookup component-service"
  echo
  ${KC} delete pod dns-probe --ignore-not-found >/dev/null 2>&1
  ${KC} run dns-probe --image=busybox:1.36 --restart=Never --rm -i --timeout=90s \
      -- nslookup component-service 2>&1
  echo
  echo "--- FQDN completo ---"
  ${KC} delete pod dns-probe --ignore-not-found >/dev/null 2>&1
  ${KC} run dns-probe --image=busybox:1.36 --restart=Never --rm -i --timeout=90s \
      -- nslookup component-service.default.svc.cluster.local 2>&1
} > "${OUT_DIR}/11-dns.txt"
${KC} delete pod dns-probe --ignore-not-found >/dev/null 2>&1

# --- Resumen en Markdown ------------------------------------------------------
{
  echo "# Evidencia — ${LABEL}"
  echo
  echo "- **Capturado:** ${STAMP} (UTC)"
  echo "- **Cliente:** \`${KC}\`"
  echo
  echo "## Nodos del cluster"
  echo
  echo '```'
  cat "${OUT_DIR}/01-nodes.txt"
  echo '```'
  echo
  echo "## Distribucion de pods entre nodos"
  echo
  echo '```'
  cat "${OUT_DIR}/02-pods.txt"
  echo '```'
  echo
  echo "## Endpoints del Service (pool del balanceador interno)"
  echo
  echo '```'
  cat "${OUT_DIR}/03-endpoints.txt"
  echo '```'
  echo
  echo "## Resolucion DNS del nombre logico (Service Discovery)"
  echo
  echo '```'
  cat "${OUT_DIR}/11-dns.txt"
  echo '```'
} > "${OUT_DIR}/00-RESUMEN.md"

echo
echo "=== Listo ==="
ls -1 "${OUT_DIR}" | sed 's/^/  /'
echo
echo "Resumen para pegar en el informe: ${OUT_DIR}/00-RESUMEN.md"
