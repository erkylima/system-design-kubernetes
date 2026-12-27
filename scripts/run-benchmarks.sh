#!/usr/bin/env bash
# Roda os cenários k6 (V1->V3) e grava os summaries em benchmarks/.
# SEM port-forward (guardrail): usa o NodePort 30080 / bridge socat na rede platform-lab.
# Rode com o Strata DESLIGADO (RAM). 8080 e reservado pelo Strata.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

# Um cenário por execução (sem misturar versões — evita inconsistência de carga).
SCENARIO="${1:-}"
[ -n "$SCENARIO" ] || { echo "uso: run-benchmarks.sh <v1-monolith|v1-real-pod|v2|v3>"; exit 1; }
OUT=benchmarks
mkdir -p "$OUT"

# ---------- pré-requisitos ----------
echo "==> [1/4] Verificando clusters"
for ctx in k3d-workload-app k3d-layer0-mgmt; do
  kubectl --context "$ctx" get nodes >/dev/null 2>&1 || {
    echo "  $ctx fora. Rode scripts/bring-up-all.sh (ou demo-up.sh) primeiro."; exit 1; }
done

echo "==> [2/4] Verificando stack V2/V3 no workload-app"
kubectl --context k3d-workload-app get deploy -A >/dev/null 2>&1 || {
  echo "  workload-app sem deploys? Aplique os manifests de v3-resilience-k8s/k8s."; exit 1; }

# V1 compose (8001) — sobe se não estiver de pé
if ! docker compose -f v1-monolith/docker-compose.yml ps >/dev/null 2>&1; then
  echo "==> Subindo V1 (docker compose)"
  docker compose -f v1-monolith/docker-compose.yml up -d >/dev/null
fi

# ---------- endpoint V2/V3 (8002) ----------
echo "==> [3/4] Resolvendo endpoint V2/V3"
BASE_URL="${BASE_URL:-http://localhost:8002}"
if ! curl -sf -o /dev/null "${BASE_URL}/health" 2>/dev/null; then
  # NodePort 30080 direto? senão bridge socat 8002 -> 30080
  if curl -sf -o /dev/null http://localhost:30080/health 2>/dev/null; then
    BASE_URL=http://localhost:30080
  else
    echo "  subindo bridge socat 8002 -> NodePort 30080"
    socat TCP-LISTEN:8002,fork,reuseaddr TCP:127.0.0.1:30080 >/dev/null 2>&1 &
    BRIDGE=$!
    sleep 1
  fi
fi
echo "  BASE_URL=$BASE_URL"

# ---------- cenários ----------
echo "==> [4/4] Rodando cenários"
run() {
  local name=$1 script=$2
  echo "  -- $name"
  k6 run "$script" --summary-export="$OUT/$name.json" || echo "  (falhou: $name)"
}

case "$SCENARIO" in
  v1-monolith) run v1-monolith loadtest/k6-v1-monolith.js ;;
  v1-real-pod) run v1-real-pod loadtest/k6-v1-real-pod.js ;;
  v2) BASE_URL="$BASE_URL" SCENARIO=dist run v2-dist loadtest/k6-v2-kafka.js
      BASE_URL="$BASE_URL" SCENARIO=hot  run v2-hot  loadtest/k6-v2-kafka.js ;;
  v3) BASE_URL="$BASE_URL" SCENARIO=dist run v3-dist loadtest/k6-v3-resilience.js
      BASE_URL="$BASE_URL" SCENARIO=hot  run v3-hot  loadtest/k6-v3-resilience.js ;;
  *) echo "  cenário desconhecido: $SCENARIO (use: v1-monolith|v1-real-pod|v2|v3)"; exit 1 ;;
esac

[ -n "${BRIDGE:-}" ] && kill "$BRIDGE" 2>/dev/null || true

echo ""
echo "==> Summaries em $OUT/:"
for f in "$OUT"/*.json; do
  [ -f "$f" ] && echo "  $(basename "$f")"
done
echo "Dica: resuma com python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d[\"metrics\"])' benchmarks/<cenario>.json"