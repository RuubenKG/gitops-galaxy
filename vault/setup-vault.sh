#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

DB_PASSWORD="${DB_PASSWORD:-galaxyDbPass123}"

echo "==> [1/6] Installing HashiCorp Vault in dev mode"
helm repo add hashicorp https://helm.releases.hashicorp.com >/dev/null 2>&1 || true
helm repo update hashicorp >/dev/null
helm upgrade --install vault hashicorp/vault \
  --namespace vault --create-namespace \
  --set server.dev.enabled=true \
  --set server.dev.devRootTokenId=root \
  --set injector.enabled=false \
  --set server.resources.requests.cpu=50m \
  --set server.resources.requests.memory=128Mi \
  --set server.resources.limits.cpu=300m \
  --set server.resources.limits.memory=256Mi \
  --wait --timeout 5m

kubectl wait --for=condition=ready pod vault-0 -n vault --timeout=180s

echo "==> [2/6] Writing the database credential into Vault"
kubectl exec -n vault vault-0 -- vault kv put secret/database \
  postgres-password="${DB_PASSWORD}"
kubectl exec -n vault vault-0 -- vault kv get secret/database

echo "==> [3/6] Installing the External Secrets Operator"
helm repo add external-secrets https://charts.external-secrets.io >/dev/null 2>&1 || true
helm repo update external-secrets >/dev/null
helm upgrade --install external-secrets external-secrets/external-secrets \
  --namespace external-secrets --create-namespace \
  --set installCRDs=true \
  --wait --timeout 5m

echo "==> [4/6] Detecting the ExternalSecret API version"
if kubectl get crd externalsecrets.external-secrets.io -o jsonpath='{.spec.versions[*].name}' | grep -qw v1; then
  API_VERSION=v1
else
  API_VERSION=v1beta1
fi
echo "    external-secrets.io/${API_VERSION}"

echo "==> [5/6] Creating the Vault token Secret and ClusterSecretStore"
kubectl create secret generic vault-token \
  --namespace external-secrets \
  --from-literal=token=root \
  --dry-run=client -o yaml | kubectl apply -f -

sed "s|__API_VERSION__|${API_VERSION}|" vault/cluster-secret-store.yaml | kubectl apply -f -
sed "s|__API_VERSION__|${API_VERSION}|" vault/database-externalsecret.yaml | kubectl apply -f -

echo "==> [6/6] Waiting for the ClusterSecretStore to become ready"
sleep 10
kubectl get clustersecretstore vault-backend -o jsonpath='{.status.conditions[0].type}={.status.conditions[0].status}{"\n"}' || true
kubectl get externalsecret -n database
echo
echo "API version in use: ${API_VERSION}"
echo "Set externalSecrets.apiVersion to this in helm/gitops-galaxy/values.yaml if it is not already."
