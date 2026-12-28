#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

NS=argocd
ACCOUNT=image-updater

echo "==> [1/5] Verifying the ArgoCD local account exists"
kubectl get configmap argocd-cm -n "$NS" -o jsonpath="{.data.accounts\.$ACCOUNT}" | grep -q apiKey \
  || { echo "Account '$ACCOUNT' not found in argocd-cm. Re-run ./argocd/install.sh first."; exit 1; }
echo "    accounts.$ACCOUNT = apiKey"

echo "==> [2/5] Generating an API token for '$ACCOUNT'"
TOKEN=$(argocd account generate-token --account "$ACCOUNT")
[ -n "$TOKEN" ] || { echo "Token generation failed. Are you logged in? argocd login localhost:8081"; exit 1; }

echo "==> [3/5] Storing the token in argocd-image-updater-secret"
kubectl create secret generic argocd-image-updater-secret \
  --namespace "$NS" \
  --from-literal=argocd.token="$TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "==> [4/5] Installing ArgoCD Image Updater"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd-image-updater argo/argocd-image-updater \
  --namespace "$NS" \
  -f argocd/image-updater-values.yaml \
  --wait --timeout 5m

echo "==> [5/5] Status"
kubectl get pods -n "$NS" -l app.kubernetes.io/name=argocd-image-updater
echo
echo "Follow the logs with:"
echo "  kubectl logs -n $NS -l app.kubernetes.io/name=argocd-image-updater -f"
