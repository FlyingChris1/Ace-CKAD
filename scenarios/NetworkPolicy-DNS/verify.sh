#!/bin/bash
# Verification script for "deny-all-except-dns" NetworkPolicy
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

ns="netpol-demo2"
np="deny-all-except-dns"
pod_name="isolated"

fail() { echo "❌ $1"; exit 1; }
ok() { echo "✓ $1"; }

command -v kubectl >/dev/null 2>&1 || fail "kubectl not found in PATH"
command -v jq >/dev/null 2>&1 || fail "jq not found in PATH"

kubectl get ns "$ns" >/dev/null 2>&1 || fail "Namespace '$ns' not found"
ok "Namespace '$ns' exists"

kubectl get pod "$pod_name" -n "$ns" >/dev/null 2>&1 || fail "Pod '$pod_name' not found in '$ns'"
ok "Pod '$pod_name' exists in '$ns'"

kubectl get netpol "$np" -n "$ns" >/dev/null 2>&1 \
  || fail "NetworkPolicy '$np' not found in '$ns' (must be named exactly '$np')"
ok "NetworkPolicy '$np' exists"

# Die Policy wird für einzelne Verbindungen ausgewertet. matchLabels, matchExpressions,
# getrennte oder zusammengefasste Regeln und benannte Ports sind damit gleichwertig.
ace netpol "$ns" "$np" <<'CASES' || exit 1
+ sel app=isolated # podSelector must target the Pod labeled app=isolated
- sel app=other # podSelector must target only Pods labeled app=isolated
- in app=isolated ./app=isolated TCP/80 # All incoming traffic must be blocked (policyTypes must include Ingress, without rules)
- in app=isolated kube-system/_ UDP/53 # All incoming traffic must be blocked (policyTypes must include Ingress, without rules)
+ out app=isolated kube-system/k8s-app=kube-dns UDP/53 # DNS lookups on UDP/53 to the cluster DNS must be allowed
- out app=isolated kube-system/k8s-app=kube-dns TCP/80 # Outgoing traffic other than UDP/53 must be blocked
- out app=isolated ./app=other TCP/443 # Outgoing traffic other than UDP/53 must be blocked
- out app=isolated kube-system/k8s-app=kube-dns TCP/53 # Only UDP port 53 may be open, not TCP
- out app=isolated ./app=other UDP/5353 # Only UDP port 53 may be open
CASES
ok "Policy blocks everything except DNS on UDP/53"

echo "✅ Verification successful! NetworkPolicy '$np' in namespace '$ns' matches the expected DNS-only egress (UDP/53) with default-deny ingress."
