#!/usr/bin/env bash
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS_SRC="netpol-demo9"
NS_TGT="external-ns"
NP="external-target"
SRC_POD="source-pod"
TGT_POD="target-pod"

pass() { echo "✅ $1"; }
fail() { echo "❌ $1"; exit 1; }

echo "========================================="
echo "Verifying NetworkPolicy in '$NS_SRC'..."
echo "========================================="

# 1) Namespaces exist
kubectl get ns "$NS_SRC" >/dev/null 2>&1 \
  || fail "Namespace '$NS_SRC' not found."
kubectl get ns "$NS_TGT" >/dev/null 2>&1 \
  || fail "Namespace '$NS_TGT' not found."
pass "Namespaces '$NS_SRC' and '$NS_TGT' exist"

# 2) Pods exist
kubectl get pod "$SRC_POD" -n "$NS_SRC" >/dev/null 2>&1 \
  || fail "Pod '$SRC_POD' not found in '$NS_SRC'."
kubectl get pod "$TGT_POD" -n "$NS_TGT" >/dev/null 2>&1 \
  || fail "Pod '$TGT_POD' not found in '$NS_TGT'."
pass "Pods '$SRC_POD' and '$TGT_POD' exist"

# 3) NetworkPolicy exists
kubectl get netpol "$NP" -n "$NS_SRC" >/dev/null 2>&1 \
  || fail "NetworkPolicy '$NP' not found in '$NS_SRC'. Create it with the correct spec."
pass "NetworkPolicy '$NP' exists in '$NS_SRC'"

# Die Policy wird für einzelne Verbindungen ausgewertet. matchLabels, matchExpressions,
# getrennte oder zusammengefasste Regeln und benannte Ports sind damit gleichwertig.
ace netpol "$NS_SRC" "$NP" <<'CASES' || exit 1
+ sel app=source # podSelector must select app=source
- sel app=other # podSelector must select only app=source
+ out app=source external-ns/app=target TCP/80 # app=target in external-ns must be reachable on TCP/80
- out app=source external-ns/app=other TCP/80 # Only app=target may be reachable. namespaceSelector and podSelector must be in the same 'to' entry
- out app=source ./app=target TCP/80 # Only namespace external-ns may be reachable. namespaceSelector and podSelector must be in the same 'to' entry
- out app=source external-ns/app=target TCP/443 # Only TCP port 80 may be open (is Egress listed in policyTypes?)
CASES
pass "Egress is limited to '$NS_TGT'/app=target on TCP/80"

# 8) Live connectivity test from source-pod to target-svc
echo ""
echo "── Live connectivity test ────────────────────────"
WGET_RESULT="$(kubectl exec "$SRC_POD" -n "$NS_SRC" -- \
  wget -qO- --timeout=5 http://target-svc.external-ns:80 2>&1 || true)"

if echo "$WGET_RESULT" | grep -qi "html\|nginx\|Welcome"; then
  pass "Live test: source-pod can reach target-svc on TCP/80"
else
  fail "Live test failed: source-pod cannot reach target-svc.external-ns:80.
  Check your NetworkPolicy allows egress from app=source to app=target in '$NS_TGT' on TCP/80.
  Debug: kubectl exec $SRC_POD -n $NS_SRC -- wget -qO- http://target-svc.external-ns:80"
fi

echo ""
echo "========================================="
pass "All checks passed! NetworkPolicy is correctly configured."
echo "========================================="
