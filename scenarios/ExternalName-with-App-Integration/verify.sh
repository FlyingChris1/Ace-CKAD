#!/bin/bash
NS="store"
SVC="backend-service"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl get svc "$SVC" -n "$NS" >/dev/null 2>&1 || fail "Service '$SVC' not found in '$NS' namespace"
TYPE=$(kubectl get svc "$SVC" -n "$NS" -o jsonpath='{.spec.type}')
[ "$TYPE" = "ExternalName" ] || fail "Service type is '$TYPE', expected 'ExternalName'"
NAME=$(kubectl get svc "$SVC" -n "$NS" -o jsonpath='{.spec.externalName}')
[ "${NAME%.}" = "backend.prod.internal" ] || fail "External name is '$NAME', expected 'backend.prod.internal'"
pass "Service '$SVC' is an ExternalName service for backend.prod.internal"
