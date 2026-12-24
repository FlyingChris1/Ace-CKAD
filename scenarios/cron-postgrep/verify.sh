#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="production"
CJ="database-backup"

pass(){ echo "✅ $1"; }
fail(){ echo "❌ $1"; exit 1; }

kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace '$NS' not found."
kubectl -n "$NS" get cronjob "$CJ" >/dev/null 2>&1 || fail "CronJob '$CJ' not found in $NS."
jp(){ kubectl -n "$NS" get cj "$CJ" -o jsonpath="$1"; }

SCHED="$(jp '{.spec.schedule}')"
ace cron "$SCHED" "0 3 * * *" || fail "CronJob schedule must be daily at 3:00, '0 3 * * *' (found: $SCHED)."
IMG="$(jp '{.spec.jobTemplate.spec.template.spec.containers[0].image}')"
ace image "$IMG" postgres:13-alpine || fail "Image must be postgres:13-alpine (found: $IMG)."

OUT="$(ace trace "$NS" "cj/$CJ" sh,ash,bash || true)"
[ "$OUT" = $'Starting DB backup...\nSLEEP 10\nBackup complete at DATE' ] || fail "The command must print 'Starting DB backup...', sleep 10 seconds and print 'Backup complete at <date>'. It actually does:
  ${OUT//$'\n'/$'\n'  }"
pass "The command does what was asked for."

[[ "$(jp '{.spec.concurrencyPolicy}')" == "Forbid" ]] || fail "concurrencyPolicy must be Forbid."
[[ "$(jp '{.spec.startingDeadlineSeconds}')" == "120" ]] || fail "startingDeadlineSeconds must be 120."
[[ "$(jp '{.spec.jobTemplate.spec.template.spec.restartPolicy}')" == "Never" ]] || fail "restartPolicy must be Never."
[[ "$(jp '{.spec.successfulJobsHistoryLimit}')" == "3" ]] || fail "successfulJobsHistoryLimit must be 3."
[[ "$(jp '{.spec.failedJobsHistoryLimit}')" == "1" ]] || fail "failedJobsHistoryLimit must be 1."
pass "CronJob '$CJ' in '$NS' is configured correctly."
