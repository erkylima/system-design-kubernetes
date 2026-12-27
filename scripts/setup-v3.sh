#!/usr/bin/env bash
# Sobe o V3 (resiliência Day-2): aplica manifests + SQL de idempotência.
# Pré: plataforma V2 de pé (scripts/setup-v2.sh) — Strimzi/KEDA/Redis.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock
CTX=k3d-workload-app

echo "==> [1/2] Aplicando manifests V3 (v3-resilience-k8s/k8s)"
for f in v3-resilience-k8s/k8s/*.yaml; do
  echo "  apply $f"
  kubectl --context "$CTX" apply -f "$f"
done

echo "==> [2/2] SQL de idempotência"
echo "  v3-resilience-k8s/sql/01-idempotent-keys.sql — aplique no Postgres do ledger (psql -f ...)."

echo ""
kubectl --context "$CTX" get deploy -n payments
echo "  V3 endpoint -> http://localhost:8002 (NodePort 30080 / bridge) — k6-v3-resilience.js"