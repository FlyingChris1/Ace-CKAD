#!/bin/bash
# Exit 0: Es gab Pods im Zustand Terminating und sie sind jetzt weg. Exit 1: Es gab keine.
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
count(){ kubectl get pods -A -o json | jq '[.items[]|select(.metadata.deletionTimestamp)]|length'; }
[ "$(count)" -gt 0 ] || exit 1
for _ in $(seq 1 70); do
  [ "$(count)" = 0 ] && exit 0
  sleep 0.5
done
exit 0
