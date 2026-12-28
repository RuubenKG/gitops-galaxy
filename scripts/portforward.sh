#!/usr/bin/env bash
# Background port-forwards for local access from WSL2/Windows.
# Minikube's docker driver puts the cluster IP on a bridge network that is not
# routable from the host, so we forward instead. Re-run after any restart.
#
#   ./scripts/portforward.sh          start all
#   ./scripts/portforward.sh stop     stop all
set -uo pipefail

if [ "${1:-start}" = "stop" ]; then
  pkill -f "kubectl port-forward" 2>/dev/null && echo "Stopped." || echo "Nothing running."
  exit 0
fi

pkill -f "kubectl port-forward" 2>/dev/null || true
sleep 1

pf() {  # pf <namespace> <service> <local:remote> <label>
  if kubectl get svc -n "$1" "$2" >/dev/null 2>&1; then
    nohup kubectl port-forward -n "$1" "svc/$2" "$3" > "/tmp/pf-$4.log" 2>&1 &
    disown
    printf '  %-10s -> localhost:%s\n' "$4" "${3%%:*}"
  else
    printf '  %-10s (skipped - service not found yet)\n' "$4"
  fi
}

echo "Starting port-forwards:"
pf ingress-nginx ingress-nginx-controller 8080:80   ingress
pf argocd        argocd-server            8081:80   argocd
pf cicd          jenkins                  8082:8080 jenkins
sleep 2

cat <<'INFO'

  Application : http://dev.192.168.49.2.nip.io:8080/
                http://staging.192.168.49.2.nip.io:8080/
                http://prod.192.168.49.2.nip.io:8080/
  ArgoCD UI   : http://localhost:8081/   (user: admin)
  Jenkins     : http://localhost:8082/

  Admin password:
    kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

  Stop everything:  ./scripts/portforward.sh stop
INFO
