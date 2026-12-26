#!/usr/bin/env bash
# Cria o segundo workload cluster (workload-app-2) e registra no Crossplane do mgmt.
# Rode APÓS desligar o Strata (RAM apertada). 8080 é reservado pelo Strata.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> Criando workload-app-2 (1 agente)"
k3d cluster create workload-app-2 --network platform-lab --agents 1 --k3s-arg "--disable=traefik@server:0" || true

echo "==> Registrando kubeconfig no Crossplane (layer0-mgmt)"
tmp=$(mktemp)
k3d kubeconfig get workload-app-2 > "$tmp"
kubectl --context k3d-layer0-mgmt -n crossplane-system create secret generic workload-app-2-kubeconfig --from-file=kubeconfig="$tmp" --dry-run=client -o yaml | kubectl --context k3d-layer0-mgmt apply --server-side --force-conflicts -f -
rm -f "$tmp"

echo "==> Aplicando ProviderConfig workload-app-2"
kubectl --context k3d-layer0-mgmt apply -f v4-layer0-control-plane/crossplane/providerconfig-workload-app-2.yaml

echo "==> Clusters:"
k3d cluster list