#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

# -----------------------------------------
# VERIFY SCRIPT — app-ingress (streams.local)
# -----------------------------------------
NS="streaming"
ING="app-ingress"
HOST="streams.local"
NODEPORT=30099

# ✅ Helper functions (colored output)
green='\033[0;32m'
red='\033[0;31m'
yellow='\033[1;33m'
nc='\033[0m' # no color

pass() { echo -e "${green}✅ $1${nc}"; }
fail() { echo -e "${red}❌ $1${nc}"; exit 1; }
info() { echo -e "${yellow}➡️  $1${nc}"; }

# -----------------------------------------
# Pre-checks
# -----------------------------------------
command -v jq >/dev/null 2>&1 || fail "jq not found. Please install jq."
command -v curl >/dev/null 2>&1 || fail "curl not found."

info "Verifying Ingress '${ING}' in namespace '${NS}' ..."

# -----------------------------------------
# Ingress existence
# -----------------------------------------
if ! kubectl -n "$NS" get ingress "$ING" >/dev/null 2>&1; then
  fail "Ingress '${ING}' not found in namespace '${NS}'."
fi
pass "Ingress '${ING}' exists."

# -----------------------------------------
# Host validation
# -----------------------------------------
CLASS=$(kubectl -n "$NS" get ingress "$ING" -o json | jq -r '.spec.ingressClassName // .metadata.annotations["kubernetes.io/ingress.class"] // empty')
[[ "$CLASS" == "traefik" ]] || fail "Ingress must use the 'traefik' Ingress class (found: ${CLASS:-<none>})."

# Mehrere Regeln für denselben Host und Ports per Name sind gleichwertig.
check_path() {
  local path="$1"
  local svc="$2"
  local port="$3"

  local backend ptype _
  read -r backend ptype _ <<<"$(ace route "$NS" "$ING" "$HOST" "$path" || true)" || true
  [[ -n "$backend" ]] || fail "No rule for ${HOST}${path} found in the Ingress."
  [[ "$backend" == "$svc:$port" ]] || fail "Path '${path}' must route to '${svc}:${port}' (found: ${backend})."
  [[ "$ptype" == "Prefix" ]] || fail "Path '${path}' must have pathType 'Prefix' (found: ${ptype})."
  pass "Path '${path}' correctly routes to '${svc}:${port}' with pathType='Prefix'."
}

# -----------------------------------------
# Validate paths
# -----------------------------------------
check_path "/api" "api-service" "80"
check_path "/video" "video-service" "80"

# -----------------------------------------
# Live curl test
# -----------------------------------------
info "Testing live HTTP responses through Traefik (NodePort ${NODEPORT})..."

API_RESPONSE=$(curl -sf --retry 5 --retry-delay 1 --retry-all-errors --max-time 5 "http://${HOST}:${NODEPORT}/api" || true)
VIDEO_RESPONSE=$(curl -sf --retry 5 --retry-delay 1 --retry-all-errors --max-time 5 "http://${HOST}:${NODEPORT}/video" || true)

if [[ "$API_RESPONSE" == *"hello-from-api"* ]]; then
  pass "API path '/api' responded correctly with 'hello-from-api'."
else
  fail "API path '/api' did not respond as expected. Got: ${API_RESPONSE:-<no response>}."
fi

if [[ "$VIDEO_RESPONSE" == *"hello-from-video"* ]]; then
  pass "Video path '/video' responded correctly with 'hello-from-video'."
else
  fail "Video path '/video' did not respond as expected. Got: ${VIDEO_RESPONSE:-<no response>}."
fi

# -----------------------------------------
# Final summary
# -----------------------------------------
echo
pass "Ingress '${ING}' verification successful! 🎉"
echo "--------------------------------------------------------------"
echo "✅ Ingress structure and response checks passed successfully."
echo "Namespace : ${NS}"
echo "Host      : ${HOST}"
echo "NodePort  : ${NODEPORT}"
echo "--------------------------------------------------------------"
