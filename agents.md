# AGENTS.md — Guia Completo de Implementação Agêntica (System Design Lab)

> **Modo de Execução:** Otimizado para LLM quantizado / modo *swift* (baixo orçamento de raciocínio).
> **Regra de Ouro:** Execute **UMA micro-fase por vez**. Nunca pule para a próxima fase sem passar no critério de validação (`CHECK`).
> **Cobertura Full-Stack:** Este guia implementa **infraestrutura (`k3d`, Strimzi/Kafka, KEDA, Prometheus, Argo CD, Crossplane, ESO)** **E** **aplicações reais executáveis** (`apps/`), além do gerador de carga (`k6`) para provar gargalos e ganhos com números reais.

---

## 1. Contexto & Arquitetura Alvo (V1 → V4)

Implementar e documentar um laboratório local/reprodutível no **Ubuntu 24.04** demonstrando a evolução arquitetural de um **High-Scale Transaction Ledger & Multi-Cloud Control Plane (IDP)**:

* **V1 (Baseline Síncrona — Docker Compose + App Real):** API REST síncrona (`POST /transactions`) → PostgreSQL (ACID) → stub HTTP de notificação com latência simulada (`100ms`). **Objetivo:** provar exaustão de pool de conexões e *row lock contention* sob carga.
* **V2 (Escala Event-Driven — `k3d: workload-app` + Apps Reais):** `ingress-api` (valida schema, gera `tx_id`, publica no Kafka com chave `account_id`, responde `HTTP 202 Accepted`) → Apache Kafka (Strimzi/KRaft) → `ledger-worker` (commit manual, `CooperativeStickyAssignor`) → PostgreSQL + **Kafka UI**.
* **V3 (Resiliência, Idempotência & Day-2 — `k3d: workload-app` + App Hardened):** Evolução do `ledger-worker` com **Redis `SETNX`** + tabela `processed_transactions` (`UNIQUE tx_id`), topologia de retry não-bloqueante (`retry-5s` → `retry-30s` → `dlq`), *graceful shutdown* (`SIGTERM` + `preStop`), **KEDA** (`ScaledObject` por lag), **PDB**, **NetworkPolicy** e observabilidade (**Prometheus + Grafana**).
* **V4 (Camada Zero — Multi-Cloud Control Plane / IDP — `k3d: layer0-mgmt`):** Management Cluster isolado na mesma rede Docker (`platform-lab`) com **Argo CD (GitOps)**, **Crossplane (`XRD`, `Composition`, `XRC`)** e **External Secrets Operator (ESO)** provisionando infraestrutura via DNS interno (`https://k3d-workload-app-server-0:6443`) e entregando a `DATABASE_URL` direto para os pods da aplicação.

---

## 2. Mapa Oficial de Interfaces Web (Web UIs)

Todo script que instalar estas ferramentas **deve** exibir no terminal o link `localhost`, o comando de `port-forward` e as credenciais:

| Ferramenta | Cluster `k3d` | Namespace | Comando `port-forward` | URL Local | Credenciais |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Argo CD** | `layer0-mgmt` | `argocd` | `kubectl --context k3d-layer0-mgmt port-forward svc/argocd-server -n argocd 8080:443` | `https://localhost:8080` | `admin` / `kubectl --context k3d-layer0-mgmt -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" \| base64 -d` |
| **Grafana** | `workload-app` | `monitoring` | `kubectl --context k3d-workload-app port-forward svc/monitoring-grafana -n monitoring 3000:80` | `http://localhost:3000` | `admin` / `prom-operator` |
| **Prometheus** | `workload-app` | `monitoring` | `kubectl --context k3d-workload-app port-forward svc/monitoring-kube-prometheus-prometheus -n monitoring 9090:9090` | `http://localhost:9090` | Sem login |
| **Kafka UI** | `workload-app` | `kafka` | `kubectl --context k3d-workload-app port-forward svc/kafka-ui -n kafka 8081:8080` | `http://localhost:8081` | Sem login |

> **Sem UI nativa:** **Crossplane**, **KEDA**, **Strimzi Operator** e **ESO** são 100% API/CLI. Os recursos do Crossplane (`XRD`, `Composition`, `Claim`) aparecem graficamente na árvore do **Argo CD**.

---

## 3. Guardrails Estritos para o Agente

1. **Isolamento via `k3d`:** Nunca instale `k3s` direto no host Ubuntu; use `k3d` na rede Docker compartilhada `platform-lab`.
2. **Zero nuvem paga:** Não execute `kubectl apply` em clusters externos nem crie recursos reais em AWS/GCP.
3. **Stack de aplicação padrão:** Use **Python 3.11 + FastAPI + `psycopg` + `confluent-kafka` + `redis`** nos micro-apps em `apps/` para build ultra-rápido, baixo consumo de RAM e execução limpa pelo Qwen4 (mantendo os contratos e padrões arquiteturais portáveis para Java/Kotlin/Clojure).
4. **Determinismo:** Sempre crie arquivos nos caminhos exatos da Seção 4.
5. **Sem refatoração fora do escopo:** Altere somente os arquivos da micro-fase atual.
6. **Saída curta ao finalizar cada micro-fase:**
   * Arquivos criados/alterados
   * Comando `CHECK` executado e saída resumida
   * Status: `[PASS]` ou `[FAIL]`

---

## 4. Estrutura Completa de Diretórios Alvo

```text
system-design-lab/
├── README.md
├── STUDY_GUIDE.md
├── docs/
│   ├── 00-requirements-and-math.md
│   ├── 01-tradeoffs-script.md
│   └── 02-capacity-and-throughput.md
├── scripts/
│   ├── 00-setup-k3d-clusters.sh
│   ├── 01-install-workload-stack.sh
│   ├── 02-install-layer0-stack.sh
│   ├── 03-open-web-uis.sh
│   └── 04-build-and-import-images.sh
├── apps/
│   ├── v1/
│   │   ├── monolith-api/      # FastAPI síncrono (pool + hold)
│   │   ├── api-gateway/       # nginx edge rate limiter
│   │   └── web/               # client web (nginx estático)
│   ├── v2/
│   │   ├── ingress-api/       # HTTP 202 + Kafka producer
│   │   └── ledger-worker/     # consumer com commit manual
│   └── v3/
│       └── idempotent-worker/ # Redis SETNX + ON CONFLICT + retry/DLQ
├── loadtest/
│   ├── k6-v1-monolith.js
│   ├── k6-v2-ingress.js
│   └── test-v3-idempotency-and-dlq.py
├── v1-monolith/
│   ├── schema.sql
│   └── docker-compose.yml
├── v2-kafka-event-driven/
│   ├── k8s/
│   │   ├── kafka-kraft.yaml
│   │   ├── kafka-ui.yaml
│   │   ├── redis.yaml
│   │   ├── postgres.yaml
│   │   ├── ingress-deployment.yaml
│   │   └── worker-v2-deployment.yaml
│   ├── topics.sh
│   └── producer-contract.json
├── v3-resilience-k8s/
│   ├── sql/
│   │   └── idempotency.sql
│   ├── k8s/
│   │   ├── consumer-v3-deployment.yaml
│   │   ├── keda-scaledobject.yaml
│   │   ├── pdb.yaml
│   │   └── network-policy.yaml
│   └── config/
│       └── kafka-critical-settings.md
└── v4-layer0-control-plane/
    ├── crossplane/
    │   ├── xrd-database.yaml
    │   ├── composition-aws-rds.yaml
    │   ├── composition-gcp-sql.yaml
    │   ├── providerconfig-local.yaml
    │   └── claim-example.yaml
    ├── gitops/
    │   └── argocd-application.yaml
    └── secrets/
        └── external-secret-provider.yaml
```

---

## 5. Micro-Fases de Implementação

### FASE 0: Bootstrap, Documentação Base e Clusters `k3d`

#### Micro-fase 0.1 — Criar árvore completa de diretórios
* **Ação:** Criar todas as pastas listadas na Seção 4.
* **CHECK:** `find system-design-lab -maxdepth 3 -type d | sort` lista todos os diretórios.

#### Micro-fase 0.2 — Gerar `docs/00-requirements-and-math.md` e `docs/02-capacity-and-throughput.md`
* **Ação:**
  * `00-requirements-and-math.md`: RF (ingestão, saldo, FIFO por `account_id`), RNF (HA, consistência eventual na leitura, *exactly-once* lógico), Fora de escopo (AML, Auth externa, UI), e matemática (50M usuários × 4 tx/dia = 200M tx/dia, pico 10k TPS, payload 500 bytes, `100 GB/dia`, `5 MB/s`).
  * `02-capacity-and-throughput.md`: tabela realista com **vCPU, RAM, IOPS, TPS e Usuários Simultâneos (Vertical vs. Horizontal)** para V1, V2, V3 e V4.
* **CHECK:** Ambos os arquivos existem e contêm os números de escala.

#### Micro-fase 0.3 — Gerar `scripts/00-setup-k3d-clusters.sh`
* **Ação:** Script bash executável que:
  1. Configura `sysctl` (`fs.inotify.max_user_instances=512`, `fs.inotify.max_user_watches=524288`).
  2. Cria rede Docker compartilhada `platform-lab` (`|| true`).
  3. Cria `layer0-mgmt` (`--network platform-lab --agents 1 --k3s-arg "--disable=traefik@server:0"`).
  4. Cria `workload-app` (`--network platform-lab --agents 2 --k3s-arg "--disable=traefik@server:0"`).
  5. Imprime aviso do DNS interno `https://k3d-workload-app-server-0:6443`.
* **CHECK:** `bash -n system-design-lab/scripts/00-setup-k3d-clusters.sh` retorna código 0.

---

### FASE 1: V1 — Baseline Síncrona (Docker Compose + App Real + Teste k6)

#### Micro-fase 1.1 — Gerar `v1-monolith/schema.sql`
* **Ação:** Criar tabelas PostgreSQL:
  * `accounts(account_id UUID PRIMARY KEY, balance NUMERIC(18,2) NOT NULL DEFAULT 1000.00, updated_at TIMESTAMPTZ DEFAULT NOW())`
  * `transactions(tx_id UUID PRIMARY KEY, account_id UUID REFERENCES accounts(account_id), amount NUMERIC(18,2) NOT NULL, created_at TIMESTAMPTZ DEFAULT NOW())`
  * Inserir 1 conta seed (`00000000-0000-0000-0000-000000000001`) com saldo `1000000.00` para testes de *hot row contention*.
* **CHECK:** Sintaxe SQL válida com `INSERT` seed.

#### Micro-fase 1.2 — Gerar aplicação `apps/v1/monolith-api/`
* **Ação:** Criar `requirements.txt` (`fastapi`, `uvicorn`, `psycopg[binary]`, `psycopg_pool`), `Dockerfile` (`python:3.11-slim`) e `main.py` com:
  * `ConnectionPool` limitado (`max_size=10` para evidenciar saturação sob carga).
  * `POST /transactions`: recebe `{account_id, amount}`, gera `tx_id`, abre transação ACID (`SELECT ... FOR UPDATE`, `UPDATE accounts`, `INSERT INTO transactions`, `COMMIT`), simula notificação HTTP síncrona (`time.sleep(0.1)`), retorna `HTTP 201`.
  * `GET /accounts/{account_id}`: retorna saldo atual.
  * `GET /health`: retorna `{"status": "ok"}`.
* **CHECK:** `python3 -m py_compile apps/v1/monolith-api/main.py` retorna código 0.

#### Micro-fase 1.3 — Gerar `v1-monolith/docker-compose.yml` e `loadtest/k6-v1-monolith.js`
* **Ação:**
  * `docker-compose.yml`: `postgres`, `v1-api` (build de `../apps/v1/monolith-api`), `v1-api-real` (pool 20 + notify async, porta `8002`), `v1-gateway` (build `../apps/v1/api-gateway`, porta `8001`) e `v1-web` (build `../apps/v1/web`, porta `8082`).
  * `k6-v1-monolith.js`: rampa de 10 → 100 VUs disparando `POST http://localhost:8001/transactions` na conta seed para medir P99 e taxa de erro.
* **CHECK:** YAML válido e `k6-v1-monolith.js` referencia porta `8001`.

---

### FASE 2: V2 — Escala Event-Driven (Kafka Strimzi + Ingress 202 + Worker Real + Kafka UI)

#### Micro-fase 2.1 — Gerar `scripts/01-install-workload-stack.sh`
* **Ação:** Script bash executável apontando para `--kube-context k3d-workload-app` instalando:
  * Namespaces `kafka`, `keda`, `monitoring`, `payments`.
  * Strimzi Kafka Operator (`https://strimzi.io/install/latest?namespace=kafka`).
  * Helm `kedacore/keda`.
  * Helm `prometheus-community/kube-prometheus-stack`.
  * Ao final, **obrigatoriamente** imprime os links Web UI de **Grafana** (`http://localhost:3000`), **Prometheus** (`http://localhost:9090`) e **Kafka UI** (`http://localhost:8081`).
* **CHECK:** `bash -n` retorna 0 e contém `localhost:3000`, `localhost:9090` e `localhost:8081`.

#### Micro-fase 2.2 — Gerar `v2-kafka-event-driven/producer-contract.json` e `topics.sh`
* **Ação:**
  * `producer-contract.json`: `{tx_id, account_id, amount, currency: "BRL", timestamp, schema_version: 1}`.
  * `topics.sh`: cria `transaction-events`, `transaction-retry-5s`, `transaction-retry-30s` e `transaction-dlq` (variáveis de partições e `replication-factor` no topo).
* **CHECK:** JSON válido e `bash -n` no `topics.sh` retorna 0.

#### Micro-fase 2.3 — Gerar manifestos base em `v2-kafka-event-driven/k8s/`
* **Ação:**
  * `kafka-kraft.yaml`: Strimzi KRaft (`kafka.strimzi.io/v1beta2`, sem ZooKeeper) no namespace `kafka`.
  * `kafka-ui.yaml`: `Deployment` + `Service` (`provectuslabs/kafka-ui:latest`) na porta `8080`.
  * `redis.yaml`: `redis:7-alpine` no namespace `payments`.
  * `postgres.yaml`: `postgres:16-alpine` no namespace `payments` para os workers.
* **CHECK:** Todos são YAML válidos e `kafka-kraft.yaml` não contém `zookeeper`.

#### Micro-fase 2.4 — Gerar aplicação `apps/v2/ingress-api/`
* **Ação:** Criar `requirements.txt` (`fastapi`, `uvicorn`, `confluent-kafka`, `pydantic`), `Dockerfile` e `main.py` com:
  * `POST /transactions`: valida payload com Pydantic, gera `tx_id` (UUID v4), publica no tópico `transaction-events` com `key=account_id` (`acks=all`, `enable.idempotence=true`), retorna **`HTTP 202 Accepted`** com `{"tx_id": ..., "status": "ACCEPTED"}`.
  * `GET /health`: status ok.
* **CHECK:** `python3 -m py_compile apps/v2/ingress-api/main.py` retorna código 0.

#### Micro-fase 2.5 — Gerar aplicação `apps/v2/ledger-worker/`
* **Ação:** Criar `requirements.txt` (`confluent-kafka`, `psycopg[binary]`), `Dockerfile` e `worker.py` com:
  * Consumer group `ledger-processors`, `enable.auto.commit=False`, `partition.assignment.strategy=cooperative-sticky`.
  * Lê mensagem, executa `UPDATE accounts` + `INSERT INTO transactions` no PostgreSQL e faz `consumer.commit(msg)` manual.
* **CHECK:** `python3 -m py_compile apps/v2/ledger-worker/worker.py` retorna código 0.

#### Micro-fase 2.6 — Gerar `ingress-deployment.yaml`, `worker-v2-deployment.yaml` e `loadtest/k6-v2-ingress.js`
* **Ação:**
  * `ingress-deployment.yaml`: `Deployment` + `Service` (`v2-ingress-api:local`) no namespace `payments`.
  * `worker-v2-deployment.yaml`: `Deployment` (`v2-ledger-worker:local`) no namespace `payments`.
  * `k6-v2-ingress.js`: rampa de 50 → 500 VUs batendo no `v2-ingress-api` para comparar P99 com a V1.
* **CHECK:** YAMLs válidos e `k6-v2-ingress.js` valida status `202`.

---

### FASE 3: V3 — Resiliência, Idempotência e Day-2 (`worker-v3` Hardened + KEDA + PDB)

#### Micro-fase 3.1 — Gerar `v3-resilience-k8s/sql/idempotency.sql`
* **Ação:** Criar tabela `processed_transactions(tx_id UUID PRIMARY KEY, account_id UUID NOT NULL, status VARCHAR(20) NOT NULL, processed_at TIMESTAMPTZ DEFAULT NOW())`.
* **CHECK:** SQL válido com `PRIMARY KEY` em `tx_id`.

#### Micro-fase 3.2 — Gerar aplicação `apps/v3/idempotent-worker/`
* **Ação:** Criar `requirements.txt` (`confluent-kafka`, `psycopg[binary]`, `redis`), `Dockerfile` e `worker.py` implementando **exatamente** o fluxo V3:
  1. **Graceful Shutdown:** handler para `SIGTERM` que seta flag `running=False`, termina o processamento do evento atual, commita o offset e fecha o consumer.
  2. **Deduplicação rápida:** `redis.set(f"tx:{tx_id}", "PROCESSING", nx=True, ex=30)`. Se já existir (`COMPLETED`), pula e commita offset.
  3. **Idempotência forte (DB):** dentro de `BEGIN ... COMMIT`, faz `INSERT INTO processed_transactions ... ON CONFLICT (tx_id) DO NOTHING`. Se `rowcount == 0`, ignora mutação de saldo (zero dupla cobrança).
  4. **Retry não-bloqueante & DLQ:** se erro de validação (`poison pill`) → publica em `transaction-dlq`; se erro transitório de DB → publica em `transaction-retry-5s` → `transaction-retry-30s` → `transaction-dlq` (lendo header `x-retry-count`), sem dar `sleep` na partição.
  5. **Commit manual do offset** + `redis.set(f"tx:{tx_id}", "COMPLETED", ex=86400)`.
* **CHECK:** `python3 -m py_compile apps/v3/idempotent-worker/worker.py` retorna código 0.

#### Micro-fase 3.3 — Gerar manifestos K8s Day-2 em `v3-resilience-k8s/k8s/`
* **Ação:**
  * `consumer-v3-deployment.yaml`: `terminationGracePeriodSeconds: 45`, `preStop` (`sleep 20`), `topologySpreadConstraints` por zona, `resources.requests`/`limits`, `KAFKA_ASSIGNOR=CooperativeStickyAssignor`.
  * `keda-scaledobject.yaml`: `minReplicaCount: 6`, `maxReplicaCount: 128`, trigger `kafka` (`lagThreshold: "1000"`).
  * `pdb.yaml`: `minAvailable: "80%"`.
  * `network-policy.yaml`: egress restrito às portas `9092`, `5432`, `6432` e `6379`.
* **CHECK:** Todos os 4 YAMLs são válidos.

#### Micro-fase 3.4 — Gerar `v3-resilience-k8s/config/kafka-critical-settings.md` e `loadtest/test-v3-idempotency-and-dlq.py`
* **Ação:**
  * `kafka-critical-settings.md`: tabela de configs de Producer, Broker, Consumer e métricas de alerta (`URP`, `ActiveControllerCount`, `Consumer Lag`, `OOMKilled`).
  * `test-v3-idempotency-and-dlq.py`: script que envia o **mesmo `tx_id` 2 vezes** (prova que o saldo só muda 1 vez) e envia **1 payload corrompido** (prova que vai para `transaction-dlq`).
* **CHECK:** `python3 -m py_compile system-design-lab/loadtest/test-v3-idempotency-and-dlq.py` retorna código 0.

---

### FASE 4: V4 — Camada Zero (`layer0-mgmt`: Multi-Cloud Control Plane / IDP)

#### Micro-fase 4.1 — Gerar `scripts/02-install-layer0-stack.sh`
* **Ação:** Script bash executável apontando para `--kube-context k3d-layer0-mgmt` instalando **Argo CD**, **Crossplane** e **External Secrets Operator (ESO)**. Ao final, exibe obrigatoriamente o link `https://localhost:8080`, o comando de `port-forward` e como ler a senha `argocd-initial-admin-secret`.
* **CHECK:** `bash -n` retorna 0 e contém `https://localhost:8080`.

#### Micro-fase 4.2 — Gerar `v4-layer0-control-plane/crossplane/`
* **Ação:**
  * `xrd-database.yaml`: `XDatabase` (`group: platform.nu.internal`, `claimNames.kind: Database`) expondo apenas `type`, `size` e `cloud`.
  * `composition-aws-rds.yaml` e `composition-gcp-sql.yaml`: mapeando para RDS/Cloud SQL com backup, criptografia e tags de custo obrigatórias.
  * `providerconfig-local.yaml`: exemplo comentado apontando para `https://k3d-workload-app-server-0:6443`.
  * `claim-example.yaml`: `Claim` (`kind: Database`) minimalista para times de Produto.
* **CHECK:** Todos os YAMLs são válidos e `providerconfig-local.yaml` contém `k3d-workload-app-server-0`.

#### Micro-fase 4.3 — Gerar `v4-layer0-control-plane/gitops/argocd-application.yaml` e `secrets/external-secret-provider.yaml`
* **Ação:**
  * `argocd-application.yaml`: `selfHeal: true` e `prune: true`.
  * `external-secret-provider.yaml`: `ExternalSecret` buscando credenciais do Vault para o `ProviderConfig` do Crossplane.
* **CHECK:** Ambos são YAML válidos com `selfHeal: true`.

---

### FASE 5: Scripts de Build/UI e Documentação Final

#### Micro-fase 5.1 — Gerar `scripts/03-open-web-uis.sh` e `scripts/04-build-and-import-images.sh`
* **Ação:**
  * `03-open-web-uis.sh`: imprime todos os links (`8080`, `3000`, `9090`, `8081`), senha do Argo CD e inicia `port-forward` em background com `trap "kill 0" EXIT`.
  * `04-build-and-import-images.sh`: faz `docker build` de `v2-ingress-api:local`, `v2-ledger-worker:local` e `v3-idempotent-worker:local` e importa no cluster `k3d` via `k3d image import ... -c workload-app`.
* **CHECK:** `bash -n` retorna código 0 em ambos os scripts.

#### Micro-fase 5.2 — Gerar `docs/01-tradeoffs-script.md` e atualizar `README.md`
* **Ação:**
  * `01-tradeoffs-script.md`: resumo executivo das transições `V1→V2`, `V2→V3` e `V3→V4`.
  * `README.md`: ordem de execução (`00` → `04` → `01` → `02` → `03`), tabela de Web UIs e MCPs recomendados (incluindo Chrome DevTools, Kubernetes, Filesystem/Shell, Git/GitHub, Postgres e Prometheus).
* **CHECK:** Arquivos criados e completos.

---

## 6. Prompt de Inicialização para o Qwen4 (Modo Swift)

```text
Leia agents.md e execute APENAS a Fase 0 (Micro-fases 0.1, 0.2 e 0.3).
Respeite exatamente os caminhos de arquivo e valide o CHECK de cada micro-fase.
Responda apenas com: arquivos criados, resultado do CHECK e status [PASS]/[FAIL].
```