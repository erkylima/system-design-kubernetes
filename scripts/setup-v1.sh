#!/usr/bin/env bash
# Sobe o V1 (monolito síncrono) via docker compose: postgres + api + gateway + web.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

echo "==> Subindo V1 (docker compose em v1-monolith)"
docker compose -f v1-monolith/docker-compose.yml up -d --build

echo ""
echo "  V1 gateway -> http://localhost:8001/api   (k6-v1-monolith)"
echo "  V1 real    -> http://localhost:8002       (k6-v1-real-pod)"
docker compose -f v1-monolith/docker-compose.yml ps