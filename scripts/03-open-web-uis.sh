#!/usr/bin/env bash
# Port-forwards das Web UIs ativas. 8080 é RESERVADO pelo Strata (NÃO usar).
# Argo CD (Fase 4) em 8084, no cluster k3d-layer0-mgmt.
set -euo pipefail

pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
}
trap cleanup INT TERM

forward() {
  local ctx=$1 ns=$2 svc=$3 local=$4 remote=$5 name=$6
  kubectl --context "$ctx" port-forward -n "$ns" "svc/$svc" "$local:$remote" >/dev/null 2>&1 &
  pids+=($!)
  echo "  $name  -> http://localhost:$local"
}

forward k3d-layer0-mgmt argocd argocd-server 8084 80 "Argo CD (admin / argocd-initial-admin-secret)"
forward k3d-workload-app kafka kafka-ui 8083 8083 "Kafka UI"
forward k3d-workload-app monitoring grafana 3000 3000 "Grafana (admin/prom-operator)"
forward k3d-workload-app monitoring prometheus 9090 9090 "Prometheus"

echo ""
echo "Ctrl+C encerra todos os tunnels."
wait