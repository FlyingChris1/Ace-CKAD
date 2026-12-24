#!/usr/bin/env bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

ns="netpol-demo1"
np="allow-frontend"

fail(){ echo "❌ $1"; exit 1; }
ok(){ echo "✓ $1"; }

# Namespace
kubectl get ns "$ns" >/dev/null 2>&1 || fail "Namespace '$ns' not found"
ok "Namespace '$ns' exists"

# Pods
kubectl get pod backend  -n "$ns" >/dev/null 2>&1 || fail "Pod 'backend' not found in '$ns'"
kubectl get pod frontend -n "$ns" >/dev/null 2>&1 || fail "Pod 'frontend' not found in '$ns'"
ok "Pods 'backend' and 'frontend' exist"

# NetworkPolicy presence
kubectl get netpol "$np" -n "$ns" >/dev/null 2>&1 || fail "NetworkPolicy '$np' not found in '$ns'"
ok "NetworkPolicy '$np' exists"

# Spec checks with jq
# Die Policy wird für einzelne Verbindungen ausgewertet. matchLabels, matchExpressions,
# getrennte oder zusammengefasste Regeln und benannte Ports sind damit gleichwertig.
ace netpol "$ns" "$np" <<'CASES' || exit 1
+ sel app=backend # podSelector must select the backend Pod (app=backend)
- sel role=frontend # podSelector must select only the backend Pod, not the frontend Pod
+ in app=backend ./role=frontend TCP/80 # Pods labeled role=frontend must be allowed on TCP/80
- in app=backend ./role=other TCP/80 # Only Pods labeled role=frontend may reach the backend
- in app=backend ./_ TCP/80 # Pods without the label role=frontend must not reach the backend
- in app=backend ./role=frontend TCP/8080 # Only TCP port 80 may be open
- in app=backend ./role=frontend UDP/80 # Only TCP may be allowed on port 80, not UDP
+ out app=backend ./role=other TCP/443 # policyTypes must be [Ingress] only, egress must stay unrestricted
CASES
ok "Policy allows exactly role=frontend on TCP/80 to app=backend"
echo "✅ Verification successful!"
