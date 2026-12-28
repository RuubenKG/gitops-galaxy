#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

ENV_FILE="${HOME}/gitops-galaxy.env"
[ -f "$ENV_FILE" ] || { echo "Missing $ENV_FILE"; exit 1; }
source "$ENV_FILE"

echo "==> [1/4] Building the Jenkins image into Minikube's Docker daemon"
eval "$(minikube docker-env)"
docker build -t gitops-jenkins:1.0 ./docker/jenkins
eval "$(minikube docker-env -u)"

echo "==> [2/4] Applying Jenkins manifests"
kubectl apply -f k8s/cicd/jenkins.yaml

echo "==> [3/4] Waiting for Jenkins"
kubectl rollout status deployment/jenkins -n cicd --timeout=600s

echo "==> [4/4] Generating an ArgoCD token for the pipeline"
CI_TOKEN=$(argocd account generate-token --account image-updater)
echo
echo "Add these three credentials in the Jenkins UI (Manage Jenkins > Credentials > System > Global):"
echo
echo "  ID: dockerhub-creds   Kind: Username with password"
echo "     Username: ${DOCKERHUB_USER}"
echo "     Password: <your Docker Hub token>"
echo
echo "  ID: gitea-creds       Kind: Username with password"
echo "     Username: ${GIT_USER}"
echo "     Password: <your Gitea token>"
echo
echo "  ID: argocd-token      Kind: Secret text"
echo "     Secret: ${CI_TOKEN}"
echo
echo "Initial admin password:"
kubectl exec -n cicd deploy/jenkins -- cat /var/jenkins_home/secrets/initialAdminPassword 2>/dev/null || echo "  (setup wizard disabled - log in as admin with no password)"
echo
echo "Then: ./scripts/portforward.sh   and open http://localhost:8082/"
