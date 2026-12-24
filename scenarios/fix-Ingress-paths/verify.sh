#!/usr/bin/env bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

# Robust validator for Food Delivery App ingress & services
# Usage: ./validate-food-delivery.sh
# or set environment variables before running:
# NAMESPACE, INGRESS_NAME, DOMAIN, NODE_PORT

NAMESPACE="${NAMESPACE:-food-app}"
INGRESS_NAME="${INGRESS_NAME:-food-app-ingress}"
DOMAIN="${DOMAIN:-fast.delivery.io}"
NODE_PORT="${NODE_PORT:-32080}"

# Helpers
fail(){ echo "❌ $*" >&2; exit 1; }
info(){ echo "ℹ️  $*"; }
pass(){ echo "✅ $*"; }
run_kubectl(){ kubectl -n "$NAMESPACE" "$@"; }

# Check kubectl access
kubectl version --client >/dev/null 2>&1 || fail "kubectl client not available."

info "Validating configuration (namespace=$NAMESPACE, ingress=$INGRESS_NAME, domain=$DOMAIN, nodePort=$NODE_PORT)"
echo

# 1) Existence checks
info "Checking resources exist..."
run_kubectl get ns "$NAMESPACE" >/dev/null 2>&1 || fail "Namespace '$NAMESPACE' not found."
run_kubectl get ingress "$INGRESS_NAME" >/dev/null 2>&1 || fail "Ingress '$INGRESS_NAME' not found in namespace '$NAMESPACE'."
pass "Namespace and Ingress exist."

# 2) Ingress checks (class, host, paths)
info "Inspecting Ingress..."
ING_JSONPATH_PREFIX="{.spec}"
ING_CLASS=$(run_kubectl get ingress "$INGRESS_NAME" -o jsonpath='{.spec.ingressClassName}' 2>/dev/null || echo "")
info "IngressClassName: ${ING_CLASS:-<empty>}"
if [[ -z "$ING_CLASS" ]]; then
  fail "IngressClassName missing. Expected 'traefik'."
fi
if [[ "$ING_CLASS" != "traefik" ]]; then
  fail "IngressClassName must be 'traefik'. Current: '$ING_CLASS'"
fi
EXPECTED_PATHS=("/menu" "/order-details" "/payment" "/track-order")
# Das Image ist groß: beim ersten Start laden die Pods evtl. noch.
run_kubectl wait --for=condition=Available deploy --all --timeout=90s >/dev/null 2>&1 \
  || fail "Not all Pods in '$NAMESPACE' are ready yet: $(run_kubectl get pods --no-headers | grep -v ' 1/1 ' | awk '{print $1" ("$3")"}' | paste -sd' ')"

# 3) Validate backends and service selectors + endpoints
info "Validating backend services, selectors and endpoints..."
declare -A EXPECTED_BACKENDS=( ["/menu"]="menu-service:8001" ["/order-details"]="order-service:8002" ["/payment"]="payment-service:8003" ["/track-order"]="tracking-service:8004" )

for p in "${EXPECTED_PATHS[@]}"; do
  found="$(ace route "$NAMESPACE" "$INGRESS_NAME" "$DOMAIN" "$p" | cut -d' ' -f1 || true)"
  expected="${EXPECTED_BACKENDS[$p]}"
  [[ -n "$found" ]] || fail "No rule for host '$DOMAIN' and path $p found in the Ingress."
  [[ "$found" == "$expected" ]] || fail "Path $p must route to $expected (found: $found)."
  info "Backend for $p -> $found"

  svc_name="${found%%:*}"
  port="${found##*:}"

  # service existence
  run_kubectl get svc "$svc_name" >/dev/null 2>&1 || fail "Service '$svc_name' (backend for $p) not found."

  # check selector
  sel_app=$(run_kubectl get svc "$svc_name" -o jsonpath='{.spec.selector.app}' 2>/dev/null || echo "")
  if [[ -z "$sel_app" ]]; then
    fail "Service '$svc_name' has no selector.app; pods will not be selected."
  fi
  if [[ "$sel_app" != "$svc_name" && "$svc_name" != "menu-service" && "$svc_name" != "order-service" && "$svc_name" != "payment-service" && "$svc_name" != "tracking-service" ]]; then
    # more lenient: just warn unless it's obviously wrong relative to expected
    info "Service '$svc_name' selector app=$sel_app (not equal to service name)"
  fi

  # endpoints
  ep_count=$(run_kubectl get endpoints "$svc_name" -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null | wc -w || true)
  if [[ -z "$ep_count" || "$ep_count" -eq 0 ]]; then
    fail "Service '$svc_name' has no endpoints (0 addresses). Fix pod labels or service selector."
  fi
  info "Service '$svc_name' has $ep_count endpoint(s)."
done

pass "Backends, selectors, and endpoints verified."

# 4) DNS / hosts check (best-effort, not strict failure)
info "Checking name resolution for $DOMAIN..."
if grep -q "$DOMAIN" /etc/hosts 2>/dev/null; then
  info "/etc/hosts contains $DOMAIN"
else
  # try system DNS
  if command -v host >/dev/null 2>&1; then
    if host "$DOMAIN" >/dev/null 2>&1; then
      info "System DNS resolves $DOMAIN"
    else
      info "WARNING: $DOMAIN not found in /etc/hosts and DNS did not resolve it. NodePort test will use manual Host header + node IP."
    fi
  else
    info "NOTE: 'host' command not available; skipping DNS check. If DNS doesn't resolve, ensure /etc/hosts contains $DOMAIN."
  fi
fi

# 5) Find a node IP to test NodePort
info "Selecting a node IP for NodePort access..."
NODE_IP=$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.addresses[?(@.type=="InternalIP")].address}{"\n"}{end}' | grep -v '^$' | head -n1 || true)
if [[ -z "$NODE_IP" ]]; then
  fail "Could not obtain a node internal IP for NodePort testing."
fi
info "Using node IP: $NODE_IP"

# 6) HTTP tests for each path
info "Testing HTTP endpoints through NodePort (with Host header '$DOMAIN')..."
for p in "${EXPECTED_PATHS[@]}"; do
  url="http://${NODE_IP}:${NODE_PORT}${p}"
  info "Requesting $url"
  http_code=$(curl -sS -o /tmp/resp_body_$$ -w "%{http_code}" -H "Host: ${DOMAIN}" --max-time 8 "$url" || echo "000")
  body=$(cat /tmp/resp_body_$$ || true)
  rm -f /tmp/resp_body_$$

  if [[ "$http_code" != "200" ]]; then
    fail "HTTP ${http_code} from $url. Check ingress/router and backend service for path $p."
  fi

  # expected content keywords
  case "$p" in
    /menu) expected_kw='"categories"' ;;
    /order-details) expected_kw='"placed_at"' ;;
    /payment) expected_kw='"transaction_id"' ;;
    /track-order) expected_kw='"driver_name"' ;;
    *) expected_kw="" ;;
  esac

  if [[ -n "$expected_kw" ]]; then
    if ! printf '%s' "$body" | grep -q -F "$expected_kw"; then
      fail "HTTP 200, but the response for $p does not come from the expected service (missing $expected_kw)."
    else
      info "$p -> HTTP 200 and contains '$expected_kw'."
    fi
  else
    info "$p -> HTTP 200"
  fi
done

pass "All endpoints returned HTTP 200 (and content checks where matched)."

echo
echo "🎉 Final summary:"
echo "  Namespace: $NAMESPACE"
echo "  Ingress: $INGRESS_NAME (class: $ING_CLASS, host: $DOMAIN)"
echo "  Node used for NodePort tests: $NODE_IP:$NODE_PORT"
echo "  Paths validated: ${EXPECTED_PATHS[*]}"
echo
pass "Food Delivery App validation completed successfully."

exit 0
