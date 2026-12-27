#!/usr/bin/env bash
# Um comando unico: sobe clusters, registra workload-app-2, dispara o demo, abre o Argo.
# Rode com o Strata DESLIGADO (RAM). 8080 e reservado pelo Strata.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> [1/3] Subindo clusters"
k3d cluster start layer0-mgmt 2>/dev/null || true
k3d cluster start workload-app 2>/dev/null || true
k3d cluster start workload-app-2 2>/dev/null || true
for ctx in k3d-layer0-mgmt k3d-workload-app k3d-workload-app-2; do
  echo "  aguardando $ctx..."
  kubectl --context "$ctx" wait --for=condition=Ready node --all --timeout=180s 2>/dev/null || true
done

echo "==> [2/3] Registrando workload-app-2 no Crossplane"
./scripts/create-workload-app-2.sh

echo "==> [3/3] Disparando demo Argo nos 2 workloads"
./scripts/deploy-demo.sh

echo "==> Argo UI -> http://localhost:8084 (admin / argocd-initial-admin-secret). Ctrl+C encerra."
kubectl --context k3d-layer0-mgmt port-forward -n argocd svc/argocd-server 8084:80