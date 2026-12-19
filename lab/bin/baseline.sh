#!/bin/bash
# Wartet auf den Cluster und merkt sich einmalig, was zum Grundzustand gehört.
set -u
ACE=/usr/local/lib/ace
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
BASE=/var/lib/rancher/ace-baseline.txt
until kubectl wait --for=condition=Ready node/controlplane node/node01 --timeout=10s; do sleep 1; done
for d in coredns local-path-provisioner metrics-server; do
  until kubectl -n kube-system rollout status deploy/$d --timeout=60s; do sleep 1; done
done
until kubectl get --raw /apis/metrics.k8s.io/v1beta1/nodes >/dev/null; do sleep 1; done
if [ ! -s "$BASE" ]; then
  . "$ACE/bin/kinds.sh"
  list_objects > "$BASE.tmp" && mv "$BASE.tmp" "$BASE"
fi
"$ACE/bin/init-root.sh"
touch /run/ace-ready
