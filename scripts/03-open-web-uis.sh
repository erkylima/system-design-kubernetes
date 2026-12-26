#!/usr/bin/env bash
# Port-forwards das Web UIs ativas. 8080 é RESERVADO pelo Strata (NÃO usar).
# 8084 fica reservado para o Argo CD da Fase 4.
set -euo pipefail

pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
}
trap cleanup INT TERM

forward() {
  local ns=$1 svc=$2 local=$3 remote=$4 name=$5
  kubectl port-forward -n "$ns" "svc/$svc" "$local:$remote" >/dev/null 2>&1 &
  pids+=($!)
  echo "  $name  -> http://localhost:$local"
}

forward kafka kafka-ui 8083 8083 "Kafka UI"
forward monitoring grafana 3000 3000 "Grafana (admin/admin)"
forward monitoring prometheus 9090 9090 "Prometheus"

echo ""
echo "Ctrl+C encerra todos os tunnels."
wait