#!/bin/bash
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NAMESPACE="class-1a"
INGRESS_NAME="hero-reg-ingress"
HOSTNAME="heroes.ua-academy.com"
TLS_SECRET="ua-heroes-tls"

ERRORS=0

echo "Verifying Ingress configuration..."
echo ""

# 1) Ingress exists
if ! kubectl get ingress "${INGRESS_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
  echo "FAIL: Ingress '${INGRESS_NAME}' not found in namespace '${NAMESPACE}'"
  exit 1
fi
echo "PASS: Ingress '${INGRESS_NAME}' exists"

# 2) ingressClassName is set to nginx
INGRESS_CLASS=$(kubectl get ingress "${INGRESS_NAME}" -n "${NAMESPACE}" -o jsonpath='{.spec.ingressClassName}')
if [ "$INGRESS_CLASS" != "nginx" ]; then
  echo "FAIL: ingressClassName is '${INGRESS_CLASS:-<empty>}', expected 'nginx'"
  ERRORS=$((ERRORS + 1))
else
  echo "PASS: ingressClassName is 'nginx'"
fi

# 3) TLS host and secret
TLS_SECRET_NAME=$(kubectl get ingress "${INGRESS_NAME}" -n "${NAMESPACE}" -o json | jq -r --arg h "$HOSTNAME" '[.spec.tls[]? | select(.hosts // [] | index($h)) | .secretName][0] // empty')
TLS_HOST=$(kubectl get ingress "${INGRESS_NAME}" -n "${NAMESPACE}" -o json | jq -r --arg h "$HOSTNAME" '[.spec.tls[]?.hosts[]?] | if index($h) then $h else join(",") end')

if [ "$TLS_HOST" != "$HOSTNAME" ]; then
  echo "FAIL: TLS host is '${TLS_HOST}', expected '${HOSTNAME}'"
  ERRORS=$((ERRORS + 1))
else
  echo "PASS: TLS host configured correctly"
fi

if [ "$TLS_SECRET_NAME" != "$TLS_SECRET" ]; then
  echo "FAIL: TLS secret is '${TLS_SECRET_NAME}', expected '${TLS_SECRET}'"
  ERRORS=$((ERRORS + 1))
else
  echo "PASS: TLS secret configured correctly"
fi

# 4) Rule host
# Mehrere Regeln für denselben Host und Ports per Name sind gleichwertig.
for ROUTE in /register=register-service:80 /verify=verify-service:80; do
  FOUND=$(ace route "$NAMESPACE" "$INGRESS_NAME" "$HOSTNAME" "${ROUTE%%=*}" | cut -d' ' -f1)
  if [ "$FOUND" = "${ROUTE#*=}" ]; then
    echo "PASS: ${HOSTNAME}${ROUTE%%=*} routes to ${ROUTE#*=}"
  else
    echo "FAIL: ${HOSTNAME}${ROUTE%%=*} must route to ${ROUTE#*=} (found '${FOUND:-no rule}')"
    ERRORS=$((ERRORS + 1))
  fi
done

echo "Ingress status:"
kubectl get ingress "${INGRESS_NAME}" -n "${NAMESPACE}"

echo ""
echo "========================================================================"

if [ "$ERRORS" -eq 0 ]; then
  echo ""
  echo "SUCCESS — Hero Registration Portal configured correctly"
  echo ""
  echo "Configuration Summary:"
  echo "   - Ingress:    ${INGRESS_NAME}"
  echo "   - Namespace:  ${NAMESPACE}"
  echo "   - Hostname:   ${HOSTNAME}"
  echo "   - TLS Secret: ${TLS_SECRET}"
  echo "   - Routes:"
  echo "       /register -> register-service:80"
  echo "       /verify   -> verify-service:80"
  echo ""
  echo "========================================================================"
  exit 0
else
  echo ""
  echo "CONFIGURATION INCOMPLETE — found ${ERRORS} error(s)"
  echo ""
  echo "========================================================================"
  exit 1
fi
