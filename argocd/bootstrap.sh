set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Applying AppProject"
kubectl apply -f argocd/project.yaml

echo "==> Applying Applications"
kubectl apply -f argocd/apps/galaxy-dev.yaml
kubectl apply -f argocd/apps/galaxy-staging.yaml
kubectl apply -f argocd/apps/galaxy-prod.yaml

echo "==> Waiting for initial sync (up to 5 minutes)"
for app in galaxy-dev galaxy-staging galaxy-prod; do
  echo "    $app ..."
  kubectl wait --for=jsonpath='{.status.sync.status}'=Synced \
    application/"$app" -n argocd --timeout=300s || \
    echo "    !! $app not Synced yet - check: kubectl describe application $app -n argocd"
done

echo
kubectl get applications -n argocd
