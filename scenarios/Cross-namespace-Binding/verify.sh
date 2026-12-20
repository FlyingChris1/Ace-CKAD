#!/bin/bash
# Ace-CKAD: neu geschrieben. Das Original legte die Lösung selbst an und war deshalb immer erfolgreich.
set -euo pipefail

NS_TARGET="app-prod"
NS_SA="default"
SA="log-scraper-sa"
ROLE="log-reader-role"
RB="log-scraper-binding"
SA_FQN="system:serviceaccount:${NS_SA}:${SA}"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }
can(){ [ "$(kubectl auth can-i "$@" --as="$SA_FQN" 2>/dev/null || true)" = "yes" ]; }

kubectl -n "$NS_SA" get sa "$SA" >/dev/null 2>&1 || fail "ServiceAccount '$SA' not found in namespace '$NS_SA'."
pass "ServiceAccount '$SA' exists in '$NS_SA'"

kubectl -n "$NS_TARGET" get role "$ROLE" >/dev/null 2>&1 || fail "Role '$ROLE' not found in namespace '$NS_TARGET'."
RULES="$(kubectl -n "$NS_TARGET" get role "$ROLE" -o json 2>/dev/null | jq -c '[.rules[]? | {g:.apiGroups,r:.resources,v:.verbs}]' || true)"
[ "$RULES" = '[{"g":[""],"r":["pods/log"],"v":["get"]}]' ] \
  || fail "Role '$ROLE' must grant only verb 'get' on resource 'pods/log' in the core API group (found: ${RULES:-none})."
pass "Role '$ROLE' grants only get on pods/log"

kubectl -n "$NS_TARGET" get rolebinding "$RB" >/dev/null 2>&1 || fail "RoleBinding '$RB' not found in namespace '$NS_TARGET'."
REF="$(kubectl -n "$NS_TARGET" get rolebinding "$RB" -o jsonpath='{.roleRef.kind}/{.roleRef.name}' 2>/dev/null || true)"
[ "$REF" = "Role/$ROLE" ] || fail "RoleBinding '$RB' must reference Role/$ROLE (found: ${REF:-none})."
SUBJECTS="$(kubectl -n "$NS_TARGET" get rolebinding "$RB" -o jsonpath='{range .subjects[*]}{.kind}/{.namespace}/{.name} {end}' 2>/dev/null || true)"
[ "$SUBJECTS" = "ServiceAccount/$NS_SA/$SA " ] || fail "RoleBinding '$RB' must bind only ServiceAccount $NS_SA/$SA (found: ${SUBJECTS:-none})."
pass "RoleBinding '$RB' binds $NS_SA/$SA to $ROLE"

can get pods --subresource=log -n "$NS_TARGET" || fail "ServiceAccount cannot read pod logs in '$NS_TARGET'."
! can get pods -n "$NS_TARGET" || fail "ServiceAccount must not be able to get pods in '$NS_TARGET'."
! can get pods --subresource=log -n "$NS_SA" || fail "ServiceAccount must not be able to read pod logs in '$NS_SA'."
pass "Effective permissions are limited to pod logs in '$NS_TARGET'"
