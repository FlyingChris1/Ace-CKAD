#!/bin/bash
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS="jupiter"
NP="np-redis"

pass() { echo "✅ $1"; }
fail() { echo "❌ $1"; exit 1; }

command -v jq >/dev/null 2>&1 || fail "jq not found in PATH."

echo "========================================="
echo "Verifying NetworkPolicy '$NP' in '$NS'..."
echo "========================================="

# 1) Namespace exists
kubectl get namespace "$NS" >/dev/null 2>&1 \
  || fail "Namespace '$NS' not found."
pass "Namespace '$NS' exists"

# 2) NetworkPolicy exists
kubectl -n "$NS" get networkpolicy "$NP" >/dev/null 2>&1 \
  || fail "NetworkPolicy '$NP' not found in '$NS'."
pass "NetworkPolicy '$NP' exists"

# Die Policy wird für einzelne Verbindungen ausgewertet. matchLabels, matchExpressions,
# getrennte oder zusammengefasste Regeln und benannte Ports sind damit gleichwertig.
ace netpol "$NS" "$NP" <<'CASES' || exit 1
+ sel app=redis # podSelector must target app=redis
- sel app=app1 # podSelector must target only app=redis
+ in app=redis ./app=app1 TCP/6379 # app=app1 must be allowed on TCP/6379
+ in app=redis ./app=app2 TCP/6379 # app=app2 must be allowed on TCP/6379
- in app=redis ./app=test-pod TCP/6379 # Other Pods (e.g. test-pod) must be blocked
- in app=redis ./_ TCP/6379 # Pods without a matching label must be blocked
- in app=redis ./app=app1 TCP/80 # Only TCP port 6379 may be open for app1 and app2
+ out app=redis kube-system/k8s-app=kube-dns UDP/53 # Egress for DNS on UDP/53 must be allowed
+ out app=redis kube-system/k8s-app=kube-dns TCP/53 # Egress for DNS on TCP/53 must be allowed
CASES
kubectl -n "$NS" get networkpolicy "$NP" -o json | jq -e '.spec.policyTypes | index("Egress")' >/dev/null \
  || fail "policyTypes must include 'Egress'."
pass "Policy allows exactly app1 and app2 on TCP/6379, plus DNS egress"

echo ""
echo "── Live connectivity test (using nc -zv, parallel, 2s timeout) ─────────"

APP1_POD="$(kubectl -n "$NS" get pods -l app=app1 -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
TEST_POD="$(kubectl -n "$NS" get pods -l app=test-pod -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"

APP1_RESULT_FILE="$(mktemp)"
TEST_RESULT_FILE="$(mktemp)"
trap 'rm -f "$APP1_RESULT_FILE" "$TEST_RESULT_FILE"' EXIT

if [ -n "$APP1_POD" ]; then
  (
    if kubectl -n "$NS" exec "$APP1_POD" -- nc -zv -w 2 redis 6379 >/dev/null 2>&1; then
      echo "ok" > "$APP1_RESULT_FILE"
    else
      echo "fail" > "$APP1_RESULT_FILE"
    fi
  ) &
  APP1_PID=$!
fi

if [ -n "$TEST_POD" ]; then
  (
    if kubectl -n "$NS" exec "$TEST_POD" -- nc -zv -w 2 redis 6379 >/dev/null 2>&1; then
      echo "ok" > "$TEST_RESULT_FILE"
    else
      echo "fail" > "$TEST_RESULT_FILE"
    fi
  ) &
  TEST_PID=$!
fi

[ -n "${APP1_PID:-}" ] && wait "$APP1_PID"
[ -n "${TEST_PID:-}" ] && wait "$TEST_PID"

if [ -n "$APP1_POD" ]; then
  if [ "$(cat "$APP1_RESULT_FILE" 2>/dev/null)" = "ok" ]; then
    pass "Live test: app1 CAN reach redis:6379 (expected — allowed by policy)"
  else
    fail "Live test: app1 cannot reach redis:6379. Check your ingress rule allows app=app1 on TCP/6379."
  fi
else
  echo "⚠️  Skipping live test — no app1 pod found."
fi

if [ -n "$TEST_POD" ]; then
  if [ "$(cat "$TEST_RESULT_FILE" 2>/dev/null)" = "ok" ]; then
    fail "Live test: test-pod CAN reach redis:6379 — this should be BLOCKED by the policy."
  else
    pass "Live test: test-pod is correctly BLOCKED from redis:6379 (expected — denied by policy)"
  fi
else
  echo "⚠️  Skipping live test — no test-pod found."
fi

echo ""
echo "========================================="
pass "All checks passed! NetworkPolicy is correctly configured."
echo "========================================="
