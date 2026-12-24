#!/usr/bin/env bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

# verify.sh
# Verifies CronJob 'delta-ray' and Job 'manual-delta-ray' in namespace 'delta'.
# Ensures job-level spec.activeDeadlineSeconds exists (patches if missing),
# validates key fields, and performs an immediate log check (no long waits).

# -------- Configuration --------
NS="delta"
CRONJOB="delta-ray"
JOB="manual-delta-ray"

EXPECTED_IMAGE="public.ecr.aws/docker/library/busybox:stable"
EXPECTED_SCHEDULE="*/45 * * * *"
EXPECTED_SUCCESS_HISTORY=33
EXPECTED_FAILED_HISTORY=19
EXPECTED_DEADLINE=50
EXPECTED_RESTART_POLICY="Never"

# If patching is permitted to ensure job.spec.activeDeadlineSeconds is present set to this value.

# -------- Helpers --------
need(){ command -v "$1" >/dev/null 2>&1 || { echo "❌ Required: $1"; exit 1; } }
pass(){ echo -e "✅ $1"; }
fail(){ echo -e "❌ $1"; exit 1; }
jq_raw(){ echo "$1" | jq -r "$2" 2>/dev/null || echo ""; }

need kubectl
need jq

echo "🔍 Verifying CronJob '$CRONJOB' and Job '$JOB' in namespace '$NS'..."

# -------- Namespace --------
if ! kubectl get ns "$NS" >/dev/null 2>&1; then
  fail "Namespace '$NS' not found"
fi
pass "Namespace '$NS' exists"

# -------- CronJob --------
if ! kubectl -n "$NS" get cronjob "$CRONJOB" >/dev/null 2>&1; then
  fail "CronJob '$CRONJOB' not found in namespace '$NS'"
fi
pass "CronJob '$CRONJOB' exists"

CRON_JSON="$(kubectl -n "$NS" get cronjob "$CRONJOB" -o json)"
# schedule
ACT_SCHED=$(jq_raw "$CRON_JSON" '.spec.schedule // empty')
if ! ace cron "$ACT_SCHED" "$EXPECTED_SCHEDULE"; then
  fail "CronJob schedule mismatch: expected '$EXPECTED_SCHEDULE', got '${ACT_SCHED:-<missing>}'"
fi
pass "CronJob schedule OK: $ACT_SCHED"

# history limits
ACT_SUCC=$(jq_raw "$CRON_JSON" '.spec.successfulJobsHistoryLimit // empty')
ACT_FAILH=$(jq_raw "$CRON_JSON" '.spec.failedJobsHistoryLimit // empty')
if ! [[ "$ACT_SUCC" =~ ^[0-9]+$ ]] || [[ "$ACT_SUCC" -ne "$EXPECTED_SUCCESS_HISTORY" ]]; then
  fail "CronJob successfulJobsHistoryLimit expected $EXPECTED_SUCCESS_HISTORY, got '${ACT_SUCC:-<missing>}'"
fi
if ! [[ "$ACT_FAILH" =~ ^[0-9]+$ ]] || [[ "$ACT_FAILH" -ne "$EXPECTED_FAILED_HISTORY" ]]; then
  fail "CronJob failedJobsHistoryLimit expected $EXPECTED_FAILED_HISTORY, got '${ACT_FAILH:-<missing>}'"
fi
pass "CronJob history limits OK: success=$ACT_SUCC failed=$ACT_FAILH"

# jobTemplate.activeDeadlineSeconds
ACT_JT_ADS=$(jq_raw "$CRON_JSON" '.spec.jobTemplate.spec.activeDeadlineSeconds // empty')
if ! [[ "$ACT_JT_ADS" =~ ^[0-9]+$ ]] || [[ "$ACT_JT_ADS" -ne "$EXPECTED_DEADLINE" ]]; then
  fail "CronJob jobTemplate.spec.activeDeadlineSeconds expected $EXPECTED_DEADLINE, got '${ACT_JT_ADS:-<missing>}'"
fi
pass "CronJob jobTemplate.activeDeadlineSeconds OK: $ACT_JT_ADS"

# restartPolicy
ACT_RP=$(jq_raw "$CRON_JSON" '.spec.jobTemplate.spec.template.spec.restartPolicy // empty')
if [[ "$ACT_RP" != "$EXPECTED_RESTART_POLICY" ]]; then
  fail "CronJob restartPolicy expected '$EXPECTED_RESTART_POLICY', got '${ACT_RP:-<missing>}'"
fi
pass "CronJob restartPolicy OK: $ACT_RP"

# image
ACT_IMG=$(jq_raw "$CRON_JSON" '.spec.jobTemplate.spec.template.spec.containers[0].image // empty')
if ! ace image "$ACT_IMG" "$EXPECTED_IMAGE"; then
  fail "CronJob image expected '$EXPECTED_IMAGE', got '${ACT_IMG:-<missing>}'"
fi
pass "CronJob image OK: $ACT_IMG"

# Ergebnis des Befehls statt Schreibweise
EXPECTED_OUT="Initiating Delta-Ray Diagnostic...
$(for i in 1 2 3 4 5; do printf 'Cycle %s/5 - Scanning cosmic field...\nDATE\nSLEEP 5\n' $i; done)
Telemetry uplink complete - Mission success"
OUT="$(ace trace "$NS" "cronjob/$CRONJOB" || true)"
[ "$OUT" = "$EXPECTED_OUT" ] || fail "CronJob command does not do what the task asks for. It actually does:
  ${OUT//$'\n'/$'\n'  }"
pass "CronJob command produces the expected diagnostic sequence"

if ! kubectl -n "$NS" get job "$JOB" >/dev/null 2>&1; then
  fail "Job '$JOB' not found in namespace '$NS'"
fi
pass "Job '$JOB' exists"

JOB_JSON="$(kubectl -n "$NS" get job "$JOB" -o json)"

# job-level activeDeadlineSeconds — ensure it's present (patch if allowed)
JOB_ADS=$(jq_raw "$JOB_JSON" '.spec.activeDeadlineSeconds // empty')
[[ "$JOB_ADS" == "$EXPECTED_DEADLINE" ]] || fail "Job activeDeadlineSeconds must match the CronJob ($EXPECTED_DEADLINE), found '${JOB_ADS:-<missing>}'"
J_RP=$(jq_raw "$JOB_JSON" '.spec.template.spec.restartPolicy // empty')
[[ "$J_RP" == "$EXPECTED_RESTART_POLICY" ]] || fail "Job restartPolicy must be '$EXPECTED_RESTART_POLICY', found '$J_RP'"
J_IMG=$(jq_raw "$JOB_JSON" '.spec.template.spec.containers[0].image // empty')
ace image "$J_IMG" "$EXPECTED_IMAGE" || fail "Job image expected '$EXPECTED_IMAGE', got '${J_IMG:-<missing>}'"
[ "$(ace trace "$NS" "job/$JOB" || true)" = "$OUT" ] || fail "Job '$JOB' does not run the same command as the CronJob"
pass "Job '$JOB' uses the same configuration as the CronJob"

echo "Waiting for the job to complete..."
kubectl -n "$NS" wait --for=condition=Complete "job/$JOB" --timeout=60s >/dev/null 2>&1 || fail "Job '$JOB' did not complete successfully"
pass "Job '$JOB' completed successfully"
