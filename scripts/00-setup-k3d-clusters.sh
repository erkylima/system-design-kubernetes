#!/usr/bin/env bash
# Fase 0.3 — sysctl, rede Docker 'platform-lab' e clusters k3d isolados.
set -euo pipefail

echo "==> [1/4] Garantindo sysctl para Kafka/K8s"
sysctl fs.inotify.max_user_instances=512
sysctl fs.inotify.max_user_watches=524288

echo "==> [2/4] Criando rede Docker compartilhada 'platform-lab'"
docker network create platform-lab || true

echo "==> [3/4] Criando cluster de Camada Zero 'layer0-mgmt' (1 agente)"
k3d cluster create layer0-mgmt \
  --network platform-lab \
  --agents 1 \
  --k3s-arg "--disable=traefik@server:0" || true

echo "==> [4/4] Criando cluster de Workload 'workload-app' (2 agentes)"
k3d cluster create workload-app \
  --network platform-lab \
  --agents 2 \
  --k3s-arg "--disable=traefik@server:0" || true

echo ""
echo "==> Clusters prontos:"
k3d cluster list

echo ""
echo "==> Comunicacao entre clusters (Crossplane -> Workload):"
echo "    Use o DNS interno do Docker: https://k3d-workload-app-server-0:6443"
echo "    NUNCA use 127.0.0.1 — o ProviderConfig do Crossplane no layer0-mgmt"
echo "    acessa a API do workload-app apenas via esse DNS interno da rede platform-lab."
echo ""
echo "Contextos kubectl disponiveis: k3d-layer0-mgmt e k3d-workload-app"