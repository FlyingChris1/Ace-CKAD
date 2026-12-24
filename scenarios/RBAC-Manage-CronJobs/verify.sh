#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NS="batch-processing"
SA="cron-manager-sa"
ROLE="cronjob-lifecycle-role"
RB="bind-cron-manager"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

# 0) Prereqs
command -v jq >/dev/null 2>&1 || fail "jq not found. Please install jq."

# 1) Namespace exists
kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace '$NS' not found."

# 2) ServiceAccount exists
kubectl -n "$NS" get sa "$SA" >/dev/null 2>&1 || fail "ServiceAccount '$SA' not found in '$NS'."

# 3) Role exists
kubectl -n "$NS" get role "$ROLE" >/dev/null 2>&1 || fail "Role '$ROLE' not found in '$NS'."

# 4) Role rules include cronjobs in batch with all required verbs (allow extras)
WHY="$(ace rbac "$NS" "$ROLE" batch/cronjobs:get,list,watch,create,update,patch,delete only 'batch/cronjobs:deletecollection,*')" \
  || fail "Role '$ROLE' must allow managing cronjobs.batch and nothing else ($WHY)."

# 5) RoleBinding exists
kubectl -n "$NS" get rolebinding "$RB" >/dev/null 2>&1 || fail "RoleBinding '$RB' not found in '$NS'."

# 6) RoleBinding references the correct Role and subject
RB_ROLE_KIND=$(kubectl -n "$NS" get rolebinding "$RB" -o jsonpath='{.roleRef.kind}')
RB_ROLE_NAME=$(kubectl -n "$NS" get rolebinding "$RB" -o jsonpath='{.roleRef.name}')
[[ "$RB_ROLE_KIND" == "Role" && "$RB_ROLE_NAME" == "$ROLE" ]] \
  || fail "RoleBinding '$RB' must reference Role '$ROLE' (found $RB_ROLE_KIND/$RB_ROLE_NAME)."

kubectl -n "$NS" get rolebinding "$RB" -o json | jq -e --arg sa "$SA" --arg ns "$NS" '.subjects[]? | select(.kind == "ServiceAccount" and .name == $sa and .namespace == $ns)' >/dev/null \
  || fail "RoleBinding '$RB' must bind ServiceAccount '$SA' in namespace '$NS'."

# 7) Auth checks using exit codes (most reliable)
# Should SUCCEED: create cronjobs.batch
if ! kubectl auth can-i create cronjobs.batch --as="system:serviceaccount:${NS}:${SA}" -n "$NS" >/dev/null 2>&1; then
  fail "ServiceAccount '${SA}' cannot create cronjobs in '${NS}'."
fi

# Should FAIL: create pods
if kubectl auth can-i create pods --as="system:serviceaccount:${NS}:${SA}" -n "$NS" >/dev/null 2>&1; then
  fail "ServiceAccount '${SA}' should NOT be able to create pods in '${NS}'."
fi

pass "Verification successful!"
