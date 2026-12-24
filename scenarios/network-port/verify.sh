#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS="netpol-demo8"
NP="allow-frontend-and-admin"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

# Prereqs
for p in multi-port-pod frontend admin; do
  kubectl -n "$NS" get pod "$p" >/dev/null 2>&1 || fail "Missing pod '$p' in '$NS'."
  kubectl -n "$NS" wait --for=condition=Ready pod/"$p" --timeout=180s >/dev/null 2>&1 || fail "Pod '$p' not Ready."
done
pass "Pods are present and Ready."

# NetworkPolicy presence
kubectl -n "$NS" get networkpolicy "$NP" >/dev/null 2>&1 || fail "NetworkPolicy '$NP' not found in '$NS'."

# Structural checks
# Die Policy wird für einzelne Verbindungen ausgewertet. matchLabels, matchExpressions,
# getrennte oder zusammengefasste Regeln und benannte Ports sind damit gleichwertig.
ace netpol "$NS" "$NP" <<'CASES' || exit 1
+ sel app=multi-port # podSelector must select the target Pod (app=multi-port)
- sel role=frontend # podSelector must select only the intended target
+ in app=multi-port ./role=frontend TCP/80 # role=frontend must be allowed on TCP/80
+ in app=multi-port ./role=admin TCP/443 # role=admin must be allowed on TCP/443
- in app=multi-port ./role=admin TCP/80 # TCP/80 is only for role=frontend
- in app=multi-port ./role=frontend TCP/443 # TCP/443 is only for role=admin
- in app=multi-port ./_ TCP/80 # Other sources must be denied
- in app=multi-port ./_ TCP/443 # Other sources must be denied
- in app=multi-port other-namespace/role=frontend TCP/80 # role=frontend is only allowed from the same namespace
- in app=multi-port other-namespace/role=admin TCP/443 # role=admin is only allowed from the same namespace
CASES
pass "NetworkPolicy structure looks correct."

# Functional checks
TARGET_IP="$(kubectl -n "$NS" get pod multi-port-pod -o jsonpath='{.status.podIP}')"
[ -n "$TARGET_IP" ] || fail "Could not get target pod IP."

try_nc () {
  local ns="$1"; local pod="$2"; local ip="$3"; local port="$4"
  kubectl -n "$ns" exec "$pod" -- sh -c "nc -z -w 2 ${ip} ${port} >/dev/null 2>&1"; echo $?
}

# 1) frontend -> 80 should SUCCEED
RC=$(try_nc "$NS" frontend "$TARGET_IP" 80)
[ "$RC" -eq 0 ] || fail "Expected frontend -> 80 to succeed (rc=$RC)."
pass "frontend -> 80 allowed."

# 2) frontend -> 443 should FAIL
RC=$(try_nc "$NS" frontend "$TARGET_IP" 443)
[ "$RC" -ne 0 ] || fail "Expected frontend -> 443 to be denied (rc=$RC)."
pass "frontend -> 443 denied."

# 3) admin -> 443 should SUCCEED
RC=$(try_nc "$NS" admin "$TARGET_IP" 443)
[ "$RC" -eq 0 ] || fail "Expected admin -> 443 to succeed (rc=$RC)."
pass "admin -> 443 allowed."

# 4) admin -> 80 should FAIL
RC=$(try_nc "$NS" admin "$TARGET_IP" 80)
[ "$RC" -ne 0 ] || fail "Expected admin -> 80 to be denied (rc=$RC)."
pass "admin -> 80 denied."

echo "✅ Verification successful! NetworkPolicy '$NP' enforces per-port peers in '$NS'."
