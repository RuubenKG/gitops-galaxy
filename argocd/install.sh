set -euo pipefail

NS=argocd
VALUES="$(dirname "$0")/values-argocd.yaml"

echo "==> [1/4] Adding the Argo Helm repository"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null

echo "==> [2/4] Installing ArgoCD (this pulls several images; allow a few minutes)"
helm upgrade --install argocd argo/argo-cd \
  --namespace "$NS" --create-namespace \
  -f "$VALUES" \
  --wait --timeout 10m

echo "==> [3/4] Recording the installed versions (put these in your README)"
helm list -n "$NS" -o table
kubectl get deploy -n "$NS" argocd-server \
  -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'

echo "==> [4/4] Pods"
kubectl get pods -n "$NS"

echo
echo "Initial admin password:"
kubectl -n "$NS" get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
echo
echo "Next: ./argocd/repo-secret.sh   then   kubectl apply -f argocd/project.yaml"
