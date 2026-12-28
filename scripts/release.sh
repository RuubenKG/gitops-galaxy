#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
COMPONENT="${2:-backend}"
REGISTRY_USER=oronoto

if [ -z "$VERSION" ]; then
  echo "Usage: ./scripts/release.sh <semver> [backend|frontend|both]"
  echo "Example: ./scripts/release.sh 1.0.1 backend"
  exit 1
fi

build_push() {
  local name="$1"
  local image="${REGISTRY_USER}/gitops-${name}:${VERSION}"
  echo "==> Building ${image}"
  DOCKER_BUILDKIT=0 docker build -t "$image" "./app/${name}"
  echo "==> Pushing ${image}"
  docker push "$image"
}

case "$COMPONENT" in
  backend)  build_push backend ;;
  frontend) build_push frontend ;;
  both)     build_push backend; build_push frontend ;;
  *) echo "Unknown component: $COMPONENT"; exit 1 ;;
esac

echo
echo "Pushed. Watch Image Updater decide what to do with it:"
echo "  kubectl logs -n argocd -l app.kubernetes.io/name=argocd-image-updater -f | grep -Ei 'gitops-|commit|update'"
