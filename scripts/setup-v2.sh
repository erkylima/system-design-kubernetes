#!/usr/bin/env bash
# Sobe a plataforma V2: Strimzi (Kafka KRaft), KEDA, Redis + tópicos de retry.
# Pré: clusters de pé (scripts/bring-up-all.sh). RAM enxuta.
# Nota: os manifests dos apps V2 (ingress/worker) NÃO estão no repo — só Dockerfiles em apps/v2.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock
CTX=k3d-workload-app

echo "==> [1/4] Helm Strimzi + KEDA"
helm repo add strimzi https://strimzi.io/charts/ >/dev/null 2>&1 || true
helm repo add kedacore https://keda.sh/charts/ >/dev/null 2>&1 || true
helm repo update >/dev/null 2>&1 || true
helm install strimzi strimzi/strimzi-kafka-operator -n kafka --create-namespace --kube-context "$CTX" >/dev/null 2>&1 || true
helm install keda kedacore/keda -n keda --create-namespace --kube-context "$CTX" >/dev/null 2>&1 || true

echo "==> [2/4] Kafka CR platform-kafka (KRaft, 1 réplica)"
kubectl --context "$CTX" apply -f - <<'EOF'
apiVersion: kafka.strimzi.io/v1beta2
kind: Kafka
metadata:
  name: platform-kafka
  namespace: kafka
spec:
  kafka:
    version: 3.7.0
    replicas: 1
    listeners:
      - name: plain
        port: 9092
        type: internal
        tls: false
    config:
      offsets.topic.replication.factor: 1
      transaction.state.log.replication.factor: 1
      transaction.state.log.min.isr: 1
  entities:
    topic:
      - topic: ledger
        partitions: 6
EOF

echo "==> [3/4] Redis + tópicos de retry/DLQ"
kubectl --context "$CTX" apply -f v3-resilience-k8s/k8s/redis.yaml
kubectl --context "$CTX" apply -f v3-resilience-k8s/k8s/kafka-retry-topics.yaml

echo "==> [4/4] Status"
kubectl --context "$CTX" get pods -n kafka
echo ""
echo "Gap: manifests dos apps V2 ausentes — aplique os de apps/v2 quando existirem."