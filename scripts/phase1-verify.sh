set -euo pipefail

NS="${1:-dev}"
CHART="helm/gitops-galaxy"
VALUES="environments/dev/values.yaml"

echo "==> [1/5] Linting chart"
helm lint "$CHART" -f "$VALUES"

echo "==> [2/5] Rendering all three environments (catches per-env template errors)"
for env in dev staging prod; do
  helm template "galaxy-$env" "$CHART" -f "environments/$env/values.yaml" \
    --namespace "$env" > "/tmp/rendered-$env.yaml"
  echo "    $env -> /tmp/rendered-$env.yaml ($(grep -c '^kind:' "/tmp/rendered-$env.yaml") objects)"
done

echo "==> [3/5] Installing into namespace '$NS' (DB test Job disabled until Phase 3)"
helm upgrade --install "galaxy-$NS" "$CHART" \
  -f "$VALUES" \
  --namespace "$NS" --create-namespace \
  --set testJob.enabled=false \
  --wait --timeout 5m

echo "==> [4/5] Pods"
kubectl get pods -n "$NS" -o wide

echo "==> [5/5] In-cluster smoke test (frontend -> nginx proxy -> backend)"
FE=$(kubectl get pod -n "$NS" -l app=frontend -o jsonpath='{.items[0].metadata.name}')
echo "--- GET /health via backend Service:"
kubectl exec -n "$NS" "$FE" -- wget -qO- \
  "http://galaxy-$NS-gitops-galaxy-backend:3000/health" || echo "FAILED"
echo
echo "--- GET /api/info through the frontend's nginx proxy:"
kubectl exec -n "$NS" "$FE" -- wget -qO- "http://localhost/api/info" || echo "FAILED"
echo
echo "Done. Open the app at: http://$(grep -m1 'host:' "$VALUES" | awk '{print $2}')/"
