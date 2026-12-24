#!/bin/bash
# Ace-CKAD: Beim Skript zählt die Ausgabe, nicht welcher Befehl darin steht.
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="mars"
DEP="app-server"
SCRIPT="/opt/mars/qos-check.sh"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl -n "$NS" get deploy "$DEP" >/dev/null 2>&1 || fail "Deployment '$DEP' not found in '$NS' namespace"
jp(){ kubectl -n "$NS" get deploy "$DEP" -o jsonpath="$1" 2>/dev/null; }
[ "$(jp '{.spec.replicas}')" = "3" ] || fail "Expected 3 replicas (found $(jp '{.spec.replicas}'))"
IMAGE="$(jp '{.spec.template.spec.containers[0].image}')"
ace image "$IMAGE" public.ecr.aws/nginx/nginx:stable-alpine || fail "Expected image public.ecr.aws/nginx/nginx:stable-alpine (found $IMAGE)"
res(){
  local found
  found="$(jp "{.spec.template.spec.containers[0].resources.$1}")"
  [ "$found" = "$2" ] || fail "resources.$1 must be $2 (found '$found')"
}
res requests.cpu 200m
res requests.memory 128Mi
res limits.cpu 500m
res limits.memory 256Mi
kubectl -n "$NS" rollout status "deploy/$DEP" --timeout=60s >/dev/null 2>&1 || fail "Deployment '$DEP' is not ready"
pass "Deployment '$DEP' runs 3 replicas with the required image and resources"

PODS="$(kubectl -n "$NS" get pods -o json | jq -r '.items[] | select(.metadata.deletionTimestamp == null) | "\(.metadata.name) \(.status.qosClass)"')"
while read -r pod qos; do
  [ "$qos" = "Burstable" ] || fail "Pod $pod has QoS class $qos, expected Burstable"
done <<<"$PODS"
pass "All Pods have QoS class Burstable"

[ -f "$SCRIPT" ] || fail "Script $SCRIPT not found"
if [ -x "$SCRIPT" ]; then OUT="$(cd /root && timeout 20 "$SCRIPT" 2>&1)"; else OUT="$(cd /root && timeout 20 bash "$SCRIPT" 2>&1)"; fi
grep -qiE 'NAME.*QOS' <<<"$OUT" || fail "The script output needs a header with NAME and QOS. It prints: $(head -n3 <<<"$OUT" | tr '\n' ';')"
while read -r pod qos; do
  grep -F -- "$pod" <<<"$OUT" | grep -qw "$qos" || fail "The script output does not list Pod $pod with its QoS class $qos"
done <<<"$PODS"
pass "Script lists all Pods with their QoS class"
