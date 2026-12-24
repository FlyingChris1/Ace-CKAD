#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

CR="storage-viewer-crole"
CRB="sara-storage-viewer-crbinding"
USER="sara.jones@example.com"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

# 1) ClusterRole exists
kubectl get clusterrole "${CR}" >/dev/null 2>&1 || fail "ClusterRole '${CR}' not found."

# 2) ClusterRole rules: PVCs in core group with get,list,watch
WHY="$(ace rbac - "$CR" core/persistentvolumeclaims:get,list,watch storage.k8s.io/storageclasses:get,list,watch only)" \
  || fail "ClusterRole '${CR}' must grant exactly get,list,watch on persistentvolumeclaims and storageclasses ($WHY)."

# 4) ClusterRoleBinding exists and points to the role
kubectl get clusterrolebinding "${CRB}" >/dev/null 2>&1 || fail "ClusterRoleBinding '${CRB}' not found."
ROLE_REF_OK=$(kubectl get clusterrolebinding "${CRB}" -o jsonpath='{.roleRef.kind}:{.roleRef.name}')
[[ "${ROLE_REF_OK}" == "ClusterRole:${CR}" ]] || fail "ClusterRoleBinding '${CRB}' must reference ClusterRole '${CR}'."

# 5) Subject is a User with the right name
kubectl get clusterrolebinding "${CRB}" -o json | jq -e --arg u "$USER" '.subjects[]? | select(.kind == "User" and .name == $u)' >/dev/null \
  || fail "ClusterRoleBinding '${CRB}' must bind kind=User, name='${USER}'."

# 6) Auth checks as the user
kubectl auth can-i list persistentvolumeclaims --as="${USER}" --all-namespaces | grep -qi '^yes$' || \
  fail "User ${USER} cannot list PVCs cluster-wide."
kubectl auth can-i list storageclasses --as="${USER}" | grep -qi '^yes$' || \
  fail "User ${USER} cannot list StorageClasses."

pass "Verification successful!"
