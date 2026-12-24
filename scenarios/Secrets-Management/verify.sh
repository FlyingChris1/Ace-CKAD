#!/bin/bash
# Ace-CKAD: Es zählt, dass die Werte aus db-secret im Container ankommen (env, envFrom, beliebige Key-Namen).
set -uo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="banking"
DEP="db-client"
SECRET="db-secret"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl -n "$NS" get secret "$SECRET" >/dev/null 2>&1 || fail "Secret '$SECRET' not found in $NS namespace"
kubectl -n "$NS" get deploy "$DEP" >/dev/null 2>&1 || fail "Deployment '$DEP' not found in $NS namespace"

check_var(){
  local src val
  src="$(env_source "$NS" "deploy/$DEP" "$1")"
  val="$(env_value "$NS" "deploy/$DEP" "$1")"
  case "$src" in
    "secret/$SECRET:"*)
      if [ "$val" = "$2" ]; then pass "$1 comes from Secret '$SECRET' (key ${src##*:}) with the original value"
      else fail "$1 comes from Secret '$SECRET', but its value is '$val' instead of '$2'"; fi ;;
    plain) fail "$1 is still a plain value in the Deployment. An explicit env entry also overrides envFrom." ;;
    "") fail "$1 is not set in the container. The application still needs this variable name." ;;
    *) fail "$1 must come from Secret '$SECRET' (found: $src)" ;;
  esac
}
check_var DB_USER bankadmin
check_var DB_PASS securePass123

HOST="$(env_value "$NS" "deploy/$DEP" DB_HOST)"
[ "$HOST" = "sql-service" ] || fail "DB_HOST must still be 'sql-service' (found '$HOST')"
pass "DB_HOST is still 'sql-service'"

kubectl -n "$NS" rollout status "deploy/$DEP" --timeout=60s >/dev/null 2>&1 || fail "The new Pods of '$DEP' are not running correctly"
pass "Pods are running with the updated configuration"
