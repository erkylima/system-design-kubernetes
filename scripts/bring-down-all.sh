#!/usr/bin/env bash
# Desliga tudo localmente: encerra tunnels de port-forward e para os clusters k3d.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> [1/2] Encerrando tunnels de port-forward"
pkill -f "kubectl.*port-forward" 2>/dev/null || true

echo "==> [2/2] Parando clusters k3d"
k3d cluster stop layer0-mgmt 2>/dev/null || true
k3d cluster stop workload-app 2>/dev/null || true
k3d cluster stop workload-app-2 2>/dev/null || true

echo "==> Tudo desligado."
k3d cluster list