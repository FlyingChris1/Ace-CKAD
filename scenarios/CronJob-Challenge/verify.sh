#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh
NS="batch"
NAME="task-cron"

pass(){ echo "PASS: $1"; }
fail(){ echo "FAIL: $1"; exit 1; }

kubectl get ns "$NS" >/dev/null 2>&1 || fail "Namespace '$NS' not found."
kubectl get cronjob "$NAME" -n "$NS" >/dev/null 2>&1 || fail "CronJob '$NAME' not found in namespace '$NS'."
jp(){ kubectl get cronjob "$NAME" -n "$NS" -o jsonpath="$1" 2>/dev/null; }
field(){ [ "$(jp "{.spec.jobTemplate.spec.$1}")" = "$2" ] || fail "$1 is '$(jp "{.spec.jobTemplate.spec.$1}")', expected '$2'."; pass "$1=$2"; }

ace cron "$(jp '{.spec.schedule}')" "*/5 * * * *" || fail "Schedule is '$(jp '{.spec.schedule}')', expected every 5 minutes ('*/5 * * * *')."
pass "Schedule runs every 5 minutes."
field backoffLimit 2
field completions 4
field parallelism 2
field ttlSecondsAfterFinished 120
field activeDeadlineSeconds 40
field template.spec.restartPolicy Never

IMAGE="$(jp '{.spec.jobTemplate.spec.template.spec.containers[0].image}')"
ace image "$IMAGE" busybox || fail "container image is '$IMAGE', expected 'busybox'."
pass "container image=$IMAGE"

# Ergebnis des Befehls statt Schreibweise: command/args, Zeilenumbrüche und Anführungszeichen sind egal.
OUT="$(ace trace "$NS" "cronjob/$NAME" || true)"
[ "$OUT" = $'Processing\nSLEEP 30' ] || fail "The command must print 'Processing' and then sleep 30 seconds. It actually does:
  ${OUT//$'\n'/$'\n'  }"
pass "command prints 'Processing' and sleeps 30 seconds."
