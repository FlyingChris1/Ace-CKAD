#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

pass(){ echo "[PASS] $1"; }
fail(){ echo "[FAIL] $1"; exit 1; }

ns="ops"
pod="data-mining"
svc="data-mining"
label_key="app"
label_val="crypto-mining"
img_expect="httpd:trixie"
port_expect="80"

# 1) Namespace
kubectl get ns "$ns" >/dev/null 2>&1 || fail "Namespace '$ns' not found."

# 2) Pod exists and is Running
kubectl -n "$ns" get pod "$pod" >/dev/null 2>&1 || fail "Pod '$pod' not found in '$ns'."
phase=$(kubectl -n "$ns" get pod "$pod" -o jsonpath='{.status.phase}')
[[ "$phase" == "Running" ]] || fail "Pod '$pod' is not Running (phase=$phase)."

# 3) Pod image
img=$(kubectl -n "$ns" get pod "$pod" -o jsonpath='{.spec.containers[0].image}')
ace image "$img" "$img_expect" || fail "Pod image is '$img' (expected '$img_expect')."

# 4) Pod label
label_val_found=$(kubectl -n "$ns" get pod "$pod" -o jsonpath="{.metadata.labels.$label_key}")
[[ "$label_val_found" == "$label_val" ]] || fail "Pod label $label_key=$label_val not set (found '$label_val_found')."

# 5) Container port
cport=$(kubectl -n "$ns" get pod "$pod" -o jsonpath='{.spec.containers[0].ports[*].containerPort}')
[[ " $cport " == *" $port_expect "* ]] || fail "Container port is '$cport' (expected '$port_expect')."

# 6) Service exists and targets port 80
kubectl -n "$ns" get svc "$svc" >/dev/null 2>&1 || fail "Service '$svc' not found in '$ns'."
svc_port=$(kubectl -n "$ns" get svc "$svc" -o jsonpath='{.spec.ports[0].port}')
[[ "$svc_port" == "$port_expect" ]] || fail "Service port is '$svc_port' (expected '$port_expect')."
# targetPort may be int or string; normalize

for _ in $(seq 10); do
  backends="$(ace backends "$ns" "$svc" || true)"
  [[ -n "$backends" ]] && break
  sleep 1
done
[[ -n "$backends" ]] || fail "Service '$svc' has no ready endpoints. Check labels/ports."
[[ "$backends" == "$pod $port_expect" ]] || fail "Service '$svc' must route to port $port_expect of Pod '$pod' only (found: $(echo $backends))."
pass "Service '$svc' routes port $svc_port to Pod '$pod'."

echo "All checks passed! ✅"
