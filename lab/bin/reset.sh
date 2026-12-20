#!/bin/bash
# Bringt Cluster und beide Nodes in den Grundzustand zurück.
set -u
ACE=/usr/local/lib/ace
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
BASE=/var/lib/rancher/ace-baseline.txt
. "$ACE/bin/kinds.sh"
[ -s "$BASE" ] || { echo "Cluster ist noch nicht bereit."; exit 1; }

echo "Räume Cluster auf ..."
# Lesefehler dürfen nie als "leerer Cluster" durchgehen.
now="$(list_objects)" || { echo "Cluster nicht erreichbar."; exit 1; }
extra="$(grep -vxF -f "$BASE" <<<"$now" || true)"
extra_cluster="$(grep -v ' ' <<<"$extra" | grep -vE '/(system:|kubeadm:)' || true)"
del(){ xargs -r kubectl delete --ignore-not-found --wait=false >/dev/null 2>&1; }

# Webhooks zuerst, sonst blockieren sie das Löschen ihrer eigenen Namespaces.
grep -E 'webhookconfiguration|admissionpolic' <<<"$extra_cluster" | del
nss="$(sed -n 's|^namespace/||p' <<<"$extra_cluster")"
for ns in $nss default; do
  (
    if [ "$ns" = default ]; then
      kubectl -n default delete "$SYS_KINDS" --field-selector metadata.name!=kubernetes --wait=false
      kubectl -n default delete replicasets,pods --all --force --grace-period=0 --wait=false
      kubectl -n default delete secrets,events,endpointslices --field-selector metadata.name!=kubernetes --wait=false
      kubectl -n default delete configmaps --field-selector metadata.name!=kube-root-ca.crt --wait=false
      kubectl -n default delete serviceaccounts --field-selector metadata.name!=default --wait=false
      kubectl label ns default --all- ; kubectl label ns default --overwrite kubernetes.io/metadata.name=default
    else
      kubectl delete ns "$ns" --wait=false
      kubectl -n "$ns" delete pods --all --force --grace-period=0 --wait=false
    fi
  ) >/dev/null 2>&1 &
done
wait
if [ -n "$nss" ]; then
  echo "Warte auf das Löschen der Namespaces: $(tr '\n' ' ' <<<"$nss")"
  if ! kubectl wait --for=delete $(sed 's|^|namespace/|' <<<"$nss") --timeout=60s >/dev/null 2>&1; then
    for ns in $nss; do
      kubectl get ns "$ns" -o json 2>/dev/null | jq '.spec.finalizers=[]' | kubectl replace --raw "/api/v1/namespaces/$ns/finalize" -f - >/dev/null 2>&1
    done
    kubectl wait --for=delete $(sed 's|^|namespace/|' <<<"$nss") --timeout=15s >/dev/null 2>&1 || { echo "Namespaces konnten nicht gelöscht werden."; exit 1; }
  fi
fi
grep -vE '^namespace/|webhookconfiguration|admissionpolic' <<<"$extra_cluster" | del
grep ' ' <<<"$extra" | while read -r ns obj; do kubectl -n "$ns" delete "$obj" --ignore-not-found --wait=false >/dev/null 2>&1; done
# Nachprüfen statt hoffen: Reste früherer Aufgaben würden die nächste verfälschen.
leftovers(){
  kubectl -n default get "$SYS_KINDS,replicasets,pods,configmaps,secrets,serviceaccounts" -o name || echo "Cluster nicht erreichbar"
}
for i in $(seq 60); do
  left="$(leftovers 2>/dev/null | grep -vxE 'service/kubernetes|configmap/kube-root-ca.crt|serviceaccount/default' || true)"
  [ -z "$left" ] && break
  sleep 0.5
done
[ -z "$left" ] || { echo "Im Namespace default ist noch etwas übrig: $(tr '\n' ' ' <<<"$left")"; exit 1; }
for n in controlplane node01; do
  kubectl uncordon "$n"
  kubectl patch node "$n" --type=json -p '[{"op":"remove","path":"/spec/taints"}]'
  kubectl get node "$n" -o json | jq -r '.metadata.labels|keys[]|select(test("kubernetes\\.io|k3s\\.io")|not)|.+"-"' | xargs -r kubectl label node "$n"
done >/dev/null 2>&1

echo "Setze Dateien und Container auf controlplane und node01 zurück ..."
ssh -i /shared/id_ed25519 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 node01 "$ACE/bin/reset-node.sh" &
p=$!
"$ACE/bin/reset-node.sh"
wait $p || echo "Hinweis: node01 konnte nicht vollständig zurückgesetzt werden."
exit 0
