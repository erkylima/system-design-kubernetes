#!/usr/bin/env bash
# Recria tudo em platform-lab (scrub nubank-lab): clusters + control plane V4 + demo.
# DESTRUTIVO: apaga os clusters existentes (perde estado). Rode com Strata DESLIGADO.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> [1/8] Derrubando e apagando clusters antigos"
./scripts/bring-down-all.sh 2>/dev/null || true
for c in layer0-mgmt workload-app workload-app-2; do
  k3d cluster delete "$c" 2>/dev/null || true
done

echo "==> [2/8] Recriando clusters em platform-lab"
./scripts/00-setup-k3d-clusters.sh

echo "==> [3/8] Aguardando nodes prontos"
for ctx in k3d-layer0-mgmt k3d-workload-app k3d-workload-app-2; do
  kubectl --context "$ctx" wait --for=condition=Ready node --all --timeout=180s 2>/dev/null || true
done

echo "==> [4/8] Instalando Argo CD, ESO e Crossplane (helm)"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo add external-secrets https://charts.external-secrets.io >/dev/null 2>&1 || true
helm repo add crossplane-stable https://charts.crossplane.io/stable >/dev/null 2>&1 || true
helm repo update >/dev/null 2>&1 || true
helm install argocd argo/argo-cd -n argocd --create-namespace --kube-context k3d-layer0-mgmt >/dev/null
helm install eso external-secrets/external-secrets -n external-secrets --create-namespace --kube-context k3d-layer0-mgmt >/dev/null
helm install crossplane crossplane-stable/crossplane --version 2.5.0 -n crossplane-system --create-namespace --kube-context k3d-layer0-mgmt >/dev/null
kubectl --context k3d-layer0-mgmt wait --for=condition=Ready pod -l app.kubernetes.io/name=argocd-server -n argocd --timeout=180s 2>/dev/null || true

echo "==> [5/8] Aplicando provider Crossplane (XPKG) e aguardando CRDs"
for i in $(seq 1 40); do
  kubectl --context k3d-layer0-mgmt get provider >/dev/null 2>&1 && break
  sleep 3
done
kubectl --context k3d-layer0-mgmt apply -f v4-layer0-control-plane/crossplane/provider.yaml >/dev/null
for i in $(seq 1 40); do
  kubectl --context k3d-layer0-mgmt get providerconfig >/dev/null 2>&1 && break
  sleep 3
done

echo "==> [6/8] Registrando workload-app-2 no Crossplane"
./scripts/create-workload-app-2.sh

echo "==> [7/8] Aplicando git-daemon"
kubectl --context k3d-layer0-mgmt create namespace gitops >/dev/null 2>&1 || true
kubectl --context k3d-layer0-mgmt apply -f v4-layer0-control-plane/git-server/git-daemon.yaml >/dev/null

echo "==> [8/8] Semear repo + bootstrap ledger-layer0 + demo"
./scripts/deploy-demo.sh
kubectl --context k3d-layer0-mgmt apply -f v4-layer0-control-plane/argocd/application.yaml >/dev/null

echo "==> Abrindo Argo UI (Ctrl+C encerra)"
echo "Argo -> http://localhost:8084 (admin / secret argocd-initial-admin-secret)"
kubectl --context k3d-layer0-mgmt port-forward -n argocd svc/argocd-server 8084:80