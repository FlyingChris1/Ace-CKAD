# Gemeinsame Objektliste für baseline.sh und reset.sh
CLUSTER_KINDS=validatingwebhookconfigurations,mutatingwebhookconfigurations,validatingadmissionpolicies,validatingadmissionpolicybindings,namespaces,clusterroles,clusterrolebindings,ingressclasses,persistentvolumes,storageclasses,priorityclasses,runtimeclasses,customresourcedefinitions
# Ohne configmaps/secrets/serviceaccounts: die verwaltet K3s in kube-system selbst und laufend.
SYS_KINDS=deployments,replicationcontrollers,daemonsets,statefulsets,jobs,cronjobs,services,ingresses,networkpolicies,roles,rolebindings,persistentvolumeclaims,resourcequotas,limitranges,horizontalpodautoscalers,poddisruptionbudgets
list_objects(){
  kubectl get "$CLUSTER_KINDS" -o name
  local ns
  for ns in kube-system kube-public kube-node-lease; do
    kubectl -n "$ns" get "$SYS_KINDS" -o name | sed "s|^|$ns |"
  done
}
