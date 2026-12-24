#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="legacy"
ING="legacy-ingress"
HOST="legacy.example.com"
ANN_KEY="nginx.ingress.kubernetes.io/rewrite-target"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl -n "$NS" get ingress "$ING" >/dev/null 2>&1 || fail "Ingress '$ING' not found in namespace '$NS'."
ANN="$(kubectl -n "$NS" get ingress "$ING" -o json | jq -r --arg k "$ANN_KEY" '.metadata.annotations[$k] // empty')"
[[ -n "$ANN" ]] || fail "Annotation '$ANN_KEY' is missing."

# Auch /app(/|$)(.*) mit /$2 ist richtig: Es zählt, was beim Backend ankommt.
ROUTE="$(ace route "$NS" "$ING" "$HOST" /app || true)"
read -r BACKEND _ _ TARGET <<<"$ROUTE" || true
[[ "$BACKEND" == "legacy-svc:80" ]] || fail "$HOST/app must route to legacy-svc:80 (found '${BACKEND:-<none>}')."
[[ "$TARGET" == "/" ]] || fail "The backend must receive '/' for /app, but '$ANN_KEY: $ANN' sends '$TARGET'."
pass "Ingress '$ING' routes $HOST/app to legacy-svc:80 and the backend receives '/'."
