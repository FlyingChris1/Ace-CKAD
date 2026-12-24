#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS="default"
DEP_STABLE="frontend"
DEP_CANARY="frontend-canary"
IMG_STABLE="nginx:1.19"
IMG_CANARY="nginx:1.20"
SVC="frontend-svc"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

# 1) Stable deployment exists, correct image & replicas (4)
kubectl -n "$NS" get deploy "$DEP_STABLE" >/dev/null 2>&1 || fail "Missing Deployment '$DEP_STABLE'."
STABLE_IMG="$(kubectl -n "$NS" get deploy "$DEP_STABLE" -o jsonpath='{.spec.template.spec.containers[0].image}')"
ace image "$STABLE_IMG" "$IMG_STABLE" || fail "Stable image must be '$IMG_STABLE' (found '$STABLE_IMG')."

kubectl -n "$NS" get deploy "$DEP_CANARY" >/dev/null 2>&1 || fail "Missing Deployment '$DEP_CANARY'."
CANARY_IMG="$(kubectl -n "$NS" get deploy "$DEP_CANARY" -o jsonpath='{.spec.template.spec.containers[0].image}')"
ace image "$CANARY_IMG" "$IMG_CANARY" || fail "Canary image must be '$IMG_CANARY' (found '$CANARY_IMG')."
TEMPLATE_VER="$(kubectl -n "$NS" get deploy "$DEP_CANARY" -o jsonpath='{.spec.template.metadata.labels.version}' 2>/dev/null || true)"
[[ "$TEMPLATE_VER" == "v2" ]] || fail "Canary deployment template must have label version=v2 (found '$TEMPLATE_VER')."

kubectl -n "$NS" rollout status deploy/"$DEP_STABLE" --timeout=60s >/dev/null 2>&1 || fail "Stable rollout not ready."
kubectl -n "$NS" rollout status deploy/"$DEP_CANARY" --timeout=60s >/dev/null 2>&1 || fail "Canary rollout not ready."

# 20 % ergeben sich aus den Endpunkten des Service: 4+1, 8+2 usw.
kubectl -n "$NS" get svc "$SVC" >/dev/null 2>&1 || fail "Missing Service '$SVC'."
for _ in $(seq 10); do
  EP="$(ace backends "$NS" "$SVC" | cut -d' ' -f1 | sort -u || true)"
  CANARY="$(ace pods "$NS" "deploy/$DEP_CANARY" | grep -cxFf - <(echo "$EP") || true)"
  STABLE="$(ace pods "$NS" "deploy/$DEP_STABLE" | grep -cxFf - <(echo "$EP") || true)"
  [[ "$CANARY" -gt 0 && "$STABLE" -eq $((CANARY * 4)) ]] && break
  sleep 1
done
[[ "$CANARY" -gt 0 ]] || fail "Service '$SVC' does not route to any canary pod. Do the pod labels match its selector (app=frontend)?"
[[ "$STABLE" -eq $((CANARY * 4)) ]] || fail "The canary must receive 20% of the traffic. Service '$SVC' has $STABLE stable and $CANARY canary pods ($((CANARY * 100 / (CANARY + STABLE)))%)."
pass "Verification successful! $STABLE stable (nginx:1.19) and $CANARY canary pods (nginx:1.20) behind Service '$SVC': 20% canary traffic."
