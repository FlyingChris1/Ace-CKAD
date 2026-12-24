#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS="ios"
DEP_BLUE="web-app-blue"
DEP_GREEN="web-app-green"
SVC="web-app-service"
IMG_BLUE="nginx:1.19"
IMG_GREEN="nginx:1.20"
REPL="3"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

# 1) Namespace
kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace '$NS' not found."

# 2) BLUE checks
kubectl -n "$NS" get deploy "$DEP_BLUE" >/dev/null 2>&1 || fail "Missing deployment '$DEP_BLUE'."
BIMG="$(kubectl -n "$NS" get deploy "$DEP_BLUE" -o jsonpath='{.spec.template.spec.containers[0].image}')"
ace image "$BIMG" "$IMG_BLUE" || fail "Expected BLUE image '$IMG_BLUE' (found '$BIMG')."
BREP="$(kubectl -n "$NS" get deploy "$DEP_BLUE" -o jsonpath='{.spec.replicas}')"
[[ "$BREP" == "$REPL" ]] || fail "Expected BLUE replicas=$REPL (found '$BREP')."

# 3) GREEN checks
kubectl -n "$NS" get deploy "$DEP_GREEN" >/dev/null 2>&1 || fail "Missing deployment '$DEP_GREEN'."
GIMG="$(kubectl -n "$NS" get deploy "$DEP_GREEN" -o jsonpath='{.spec.template.spec.containers[0].image}')"
ace image "$GIMG" "$IMG_GREEN" || fail "Expected GREEN image '$IMG_GREEN' (found '$GIMG')."
GREP="$(kubectl -n "$NS" get deploy "$DEP_GREEN" -o jsonpath='{.spec.replicas}')"
[[ "$GREP" == "$REPL" ]] || fail "Expected GREEN replicas=$REPL (found '$GREP')."

# 4) Service selects GREEN
kubectl -n "$NS" get svc "$SVC" >/dev/null 2>&1 || fail "Missing Service '$SVC'."
SEL_COLOR="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.spec.selector.color}')"
[[ "$SEL_COLOR" == "green" ]] || fail "Service selector 'color' must be 'green' (found '$SEL_COLOR')."

# 5) Rollouts ready
kubectl -n "$NS" rollout status "deploy/$DEP_BLUE"  --timeout=180s >/dev/null 2>&1 || fail "BLUE rollout not Ready."
kubectl -n "$NS" rollout status "deploy/$DEP_GREEN" --timeout=180s >/dev/null 2>&1 || fail "GREEN rollout not Ready."

# Der Service muss genau die drei GREEN-Pods bedienen, egal über welche weiteren Labels.
GREEN_PODS="$(ace pods "$NS" "deploy/$DEP_GREEN" | sort)"
for _ in $(seq 10); do
  EP_PODS="$(ace backends "$NS" "$SVC" | cut -d' ' -f1 | sort -u || true)"
  [[ "$EP_PODS" == "$GREEN_PODS" ]] && break
  sleep 1
done
[[ -n "$EP_PODS" ]] || fail "Service '$SVC' has no ready endpoints."
[[ "$EP_PODS" == "$GREEN_PODS" ]] || fail "Service '$SVC' must route to exactly the pods of '$DEP_GREEN' (found: $(echo $EP_PODS))."

pass "Verification successful! BLUE (nginx:1.19, 3) & GREEN (nginx:1.20, 3) exist; Service routes to GREEN; rollouts Ready; GREEN pods running."
