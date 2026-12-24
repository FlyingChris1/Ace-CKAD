#!/bin/bash
set -euo pipefail
. /usr/local/lib/ace/scenarios/_lib/lib.sh

NAMESPACE="ecommerce-platform"
DEPLOYMENT_NAME="ecommerce-frontend-deployment"
SERVICE_NAME="ecommerce-frontend-service"

fail(){ echo "❌ $1"; exit 1; }
pass(){ echo "✅ $1"; exit 0; }

echo "🔍 Verifying e-commerce platform configuration..."

# Verify deployment exists
kubectl -n $NAMESPACE get deployment $DEPLOYMENT_NAME >/dev/null 2>&1 || fail "Deployment '$DEPLOYMENT_NAME' not found in namespace '$NAMESPACE'."

# Verify deployment has 5 replicas
REPLICAS=$(kubectl -n $NAMESPACE get deployment $DEPLOYMENT_NAME -o jsonpath='{.spec.replicas}')
[[ "$REPLICAS" == "5" ]] || fail "Deployment must have 5 replicas. Current replicas: $REPLICAS"

# Verify deployment has the required label in pod template
ROLE_LABEL=$(kubectl -n $NAMESPACE get deployment $DEPLOYMENT_NAME -o jsonpath='{.spec.template.metadata.labels.role}' 2>/dev/null || true)
[[ "$ROLE_LABEL" == "webfrontend" ]] || fail "Pod template must have label 'role: webfrontend'. Current role label: '$ROLE_LABEL'"

# Verify all replicas are ready
READY_REPLICAS=$(kubectl -n $NAMESPACE get deployment $DEPLOYMENT_NAME -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo "0")
[[ "$READY_REPLICAS" == "5" ]] || fail "All 5 replicas must be ready. Ready replicas: $READY_REPLICAS"

# Verify service exists
kubectl -n $NAMESPACE get service $SERVICE_NAME >/dev/null 2>&1 || fail "Service '$SERVICE_NAME' not found in namespace '$NAMESPACE'."

# Verify service type is NodePort
SERVICE_TYPE=$(kubectl -n $NAMESPACE get service $SERVICE_NAME -o jsonpath='{.spec.type}')
[[ "$SERVICE_TYPE" == "NodePort" ]] || fail "Service type must be 'NodePort'. Current type: '$SERVICE_TYPE'"

# Verify service port is 8000
SERVICE_PORT=$(kubectl -n $NAMESPACE get service $SERVICE_NAME -o jsonpath='{.spec.ports[0].port}')
[[ "$SERVICE_PORT" == "8000" ]] || fail "Service must expose port 8000. Current port: $SERVICE_PORT"

# Der Service muss genau die 5 Pods des Deployments auf Port 80 erreichen, egal über welche Labels oder Portnamen.
EXPECTED="$(ace pods $NAMESPACE deploy/$DEPLOYMENT_NAME | sed 's/$/ 80/' | sort)"
for _ in $(seq 10); do
  BACKENDS="$(ace backends $NAMESPACE $SERVICE_NAME || true)"
  [[ "$BACKENDS" == "$EXPECTED" ]] && break
  sleep 1
done
[[ -n "$BACKENDS" ]] || fail "Service '$SERVICE_NAME' has no endpoints. Its selector must match the pod labels."
[[ "$BACKENDS" == "$EXPECTED" ]] || fail "Service '$SERVICE_NAME' must route to port 80 of the 5 deployment pods (found: $(echo "$BACKENDS" | tr '\n' ';'))."

# Get NodePort for final output
NODE_PORT=$(kubectl -n $NAMESPACE get service $SERVICE_NAME -o jsonpath='{.spec.ports[0].nodePort}')

echo ""
echo "🎉 All verifications passed!"
echo ""
echo "📊 Final Configuration Summary:"
echo "├─ 📦 Deployment: $DEPLOYMENT_NAME"
echo "│  ├─ Replicas: 5/5 ready"
echo "│  ├─ Pod Labels: app=ecommerce-frontend, role=webfrontend"
echo "│  └─ Container Port: 80"
echo "├─ 🌐 Service: $SERVICE_NAME"
echo "│  ├─ Type: NodePort"
echo "│  ├─ Port: 8000 → 80"
echo "│  ├─ NodePort: $NODE_PORT"
echo "│  └─ Endpoints: 5 pods"
echo "└─ ✅ Ready for traffic surge!"
echo ""
echo "🚀 External Access: http://localhost:$NODE_PORT"

pass "E-commerce platform successfully scaled and exposed! The deployment is now ready to handle the product launch traffic."
