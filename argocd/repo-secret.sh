set -euo pipefail

ENV_FILE="${HOME}/gitops-galaxy.env"
[ -f "$ENV_FILE" ] || { echo "Missing $ENV_FILE - see PHASE0.md step 4"; exit 1; }

source "$ENV_FILE"

: "${GIT_REPO_URL:?GIT_REPO_URL not set in $ENV_FILE}"
: "${GIT_USER:?GIT_USER not set in $ENV_FILE}"
: "${GIT_TOKEN:?GIT_TOKEN not set in $ENV_FILE}"

echo "==> Creating repository credential Secret in the argocd namespace"
kubectl create secret generic gitea-repo-creds \
  --namespace argocd \
  --from-literal=type=git \
  --from-literal=url="$GIT_REPO_URL" \
  --from-literal=username="$GIT_USER" \
  --from-literal=password="$GIT_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl label secret gitea-repo-creds -n argocd \
  argocd.argoproj.io/secret-type=repository --overwrite

echo "==> Registered:"
kubectl get secret gitea-repo-creds -n argocd \
  -o jsonpath='{.data.url}' | base64 -d; echo
echo
echo "Verify in the UI under Settings -> Repositories, or with:"
echo "  argocd repo list"
