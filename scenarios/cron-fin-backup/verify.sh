#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="payment"
CJ="db-backup"
JOB="manual-db-backup"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace '$NS' not found."
kubectl -n "$NS" get cronjob "$CJ" >/dev/null 2>&1 || fail "CronJob '$CJ' not found in $NS."
jp(){ kubectl -n "$NS" get cj "$CJ" -o jsonpath="$1"; }

SCHED="$(jp '{.spec.schedule}')"
ace cron "$SCHED" "*/10 * * * *" || fail "Schedule must be every 10 minutes, '*/10 * * * *' (found: $SCHED)."
IMG="$(jp '{.spec.jobTemplate.spec.template.spec.containers[0].image}')"
ace image "$IMG" busybox || fail "Image must be busybox (found: $IMG)."

OUT="$(ace trace "$NS" "cj/$CJ" || true)"
[[ "$OUT" == *"Starting backup"* ]] || fail "Command must print 'Starting backup'. It prints: ${OUT:-nothing}"
[[ "$OUT" == *DATE* ]] || fail "Command must print the current date. It prints: ${OUT:-nothing}"

[[ "$(jp '{.spec.jobTemplate.spec.template.spec.restartPolicy}')" == "OnFailure" ]] || fail "restartPolicy must be OnFailure."
[[ "$(jp '{.spec.successfulJobsHistoryLimit}')" == "3" ]] || fail "successfulJobsHistoryLimit must be 3."
[[ "$(jp '{.spec.failedJobsHistoryLimit}')" == "1" ]] || fail "failedJobsHistoryLimit must be 1."
DL="$(jp '{.spec.startingDeadlineSeconds}')"
[[ "$DL" == "100" ]] || fail "startingDeadlineSeconds must be 100 (found: $DL)."
pass "CronJob '$CJ' is configured correctly."

kubectl -n "$NS" get job "$JOB" >/dev/null 2>&1 || fail "Manual Job '$JOB' not found in $NS."
[ "$(ace trace "$NS" "job/$JOB" || true)" = "$OUT" ] || fail "Job '$JOB' must be based on CronJob '$CJ' and run the same command."
pass "Manual Job '$JOB' exists and runs the CronJob's command."
