#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="payments-prod"
DEPLOY="checkout-api"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace $NS does not exist."
HARD="$(kubectl -n "$NS" get quota rq-payments-prod -o json 2>/dev/null | jq -r '.spec.hard | "\(."requests.cpu") \(."requests.memory") \(."limits.cpu") \(."limits.memory")"' || true)"
[ "$HARD" = "600m 1536Mi 1 3Gi" ] || fail "ResourceQuota rq-payments-prod must stay unchanged (found: ${HARD:-none})."
kubectl -n "$NS" get deploy "$DEPLOY" >/dev/null 2>&1 || fail "Deployment $DEPLOY not found in $NS."
[ "$(kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.spec.replicas}')" = "3" ] || fail "Deployment $DEPLOY must keep its 3 replicas."

kubectl -n "$NS" rollout status "deploy/$DEPLOY" --timeout=45s >/dev/null 2>&1 \
  || fail "Not all 3 $DEPLOY Pods are running: $(kubectl -n "$NS" get events --field-selector reason=FailedCreate -o jsonpath='{.items[-1:].message}' 2>/dev/null)"
pass "All 3 $DEPLOY Pods are running under the ResourceQuota."

# Was die Pods wirklich verbrauchen dürfen. Die Quota selbst erzwingt die Obergrenzen.
USED="$(kubectl -n "$NS" get quota rq-payments-prod -o jsonpath='{.status.used.requests\.cpu} {.status.used.requests\.memory}')"
case "$USED" in
  "600m "*|*" 1536Mi") fail "The combined requests must stay below 600m CPU and 1536Mi memory (used: $USED)." ;;
esac
pass "Combined requests stay below the quota ($USED)."
