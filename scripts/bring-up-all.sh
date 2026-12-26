#!/usr/bin/env bash
# Sobe tudo localmente: clusters k3d (layer0-mgmt + workload-app) e Web UIs.
# 8080 é RESERVADO pelo Strata (NÃO usar). RAM apertada -> feche o que não usa.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> [1/3] Iniciando clusters k3d"
k3d cluster start layer0-mgmt 2>/dev/null || true
k3d cluster start workload-app 2>/dev/null || true
k3d cluster start workload-app-2 2>/dev/null || true

echo "==> [2/3] Aguardando clusters prontos"
for ctx in k3d-layer0-mgmt k3d-workload-app k3d-workload-app-2; do
  echo "  aguardando $ctx..."
  kubectl --context "$ctx" wait --for=condition=Ready node --all --timeout=180s 2>/dev/null || true
done

echo "==> [3/3] Abrindo Web UIs (Ctrl+C encerra)"
kubectl --context k3d-layer0-mgmt port-forward -n argocd svc/argocd-server 8084:80 >/dev/null 2>&1 &
echo "  Argo CD     -> http://localhost:8084  (admin / argocd-initial-admin-secret)"
kubectl --context k3d-workload-app port-forward -n kafka svc/kafka-ui 8083:8083 >/dev/null 2>&1 &
echo "  Kafka UI    -> http://localhost:8083"
kubectl --context k3d-workload-app port-forward -n monitoring svc/grafana 3000:3000 >/dev/null 2>&1 &
echo "  Grafana     -> http://localhost:3000  (admin/prom-operator)"
kubectl --context k3d-workload-app port-forward -n monitoring svc/prometheus 9090:9090 >/dev/null 2>&1 &
echo "  Prometheus  -> http://localhost:9090"

echo ""
echo "Ctrl+C encerra os tunnels."
wait