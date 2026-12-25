# AGENTS.md — Guia Completo de Implementação Agêntica (System Design Lab)

> **Modo de Execução:** Otimizado para LLM quantizado / modo *swift* (baixo orçamento de raciocínio).
> **Regra de Ouro:** Execute **UMA micro-fase por vez**. Nunca pule para a próxima fase sem passar no critério de validação (`CHECK`). Sempre que uma ferramenta possuir **UI Web**, exiba o link `localhost`, o comando de `port-forward` e como obter a senha inicial no final do script e na documentação.

---

## 1. Contexto & Objetivo do Repositório

Implementar e documentar um laboratório local/reprodutível no Ubuntu 24.04 que demonstra a evolução arquitetural de um **High-Scale Transaction Ledger & Multi-Cloud Control Plane (IDP)** em 4 estágios:

* **V1 (Baseline Síncrona — Docker Compose):** API REST síncrona → PostgreSQL (ACID) → Notificação HTTP.
* **V2 (Escala Event-Driven — k3d `workload-app`):** Ingress HTTP 202 → Apache Kafka via Strimzi/KRaft (particionado por `account_id`) → Consumer Groups desacoplados (`ledger-processors`, `notifications`, `analytics`) + **Kafka UI** para inspeção visual.
* **V3 (Resiliência & Produção em K8s — k3d `workload-app`):** Worker idempotente (Redis `SETNX` + DB `UNIQUE constraint`), Retry Topology não-bloqueante (`retry-5s` → `retry-30s` → `dlq`), Graceful Shutdown (`preStop` + `CooperativeStickyAssignor`), KEDA (`ScaledObject` por lag), PDB, NetworkPolicy e observabilidade com **Grafana** e **Prometheus**.
* **V4 (Camada Zero — Multi-Cloud Control Plane / IDP — k3d `layer0-mgmt`):** Management Cluster isolado na mesma rede Docker (`platform-lab`) com **GitOps (Argo CD)**, **Crossplane (XRD + Composition + XRC)** e **External Secrets Operator (ESO)** provisionando recursos no `workload-app` via DNS interno (`https://k3d-workload-app-server-0:6443`) e reconciliação contínua de drift.

---

## 2. Mapa Oficial de Interfaces Web (Web UIs)

Sempre que o agente gerar scripts de instalação (`01` e `02`), o `README.md` ou orientações de uso, deve exibir explicitamente a tabela de links abaixo:

| Ferramenta | Cluster k3d | Namespace | Comando `port-forward` | URL Local | Credenciais |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Argo CD** | `layer0-mgmt` | `argocd` | `kubectl --context k3d-layer0-mgmt port-forward svc/argocd-server -n argocd 8080:443` | `https://localhost:8080` | `admin` / `kubectl --context k3d-layer0-mgmt -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" \| base64 -d` |
| **Grafana** | `workload-app` | `monitoring` | `kubectl --context k3d-workload-app port-forward svc/monitoring-grafana -n monitoring 3000:80` | `http://localhost:3000` | `admin` / `prom-operator` |
| **Prometheus** | `workload-app` | `monitoring` | `kubectl --context k3d-workload-app port-forward svc/monitoring-kube-prometheus-prometheus -n monitoring 9090:9090` | `http://localhost:9090` | Sem login |
| **Kafka UI** | `workload-app` | `kafka` | `kubectl --context k3d-workload-app port-forward svc/kafka-ui -n kafka 8081:8080` | `http://localhost:8081` | Sem login |

> **Ferramentas sem UI nativa:** **Crossplane**, **KEDA**, **Strimzi Operator** e **External Secrets Operator (ESO)** são 100% API/CLI. Os recursos do Crossplane (`XRD`, `Composition`, `XRC`) podem ser visualizados graficamente dentro da árvore do **Argo CD**.

---

## 3. Regras Estritas para o Agente (Guardrails)

1. **Isolamento local via `k3d`:** Nunca instale `k3s` direto no host Ubuntu; use `k3d` na rede Docker compartilhada `platform-lab`.
2. **Zero alucinação de nuvem paga:** Não execute `kubectl apply` em clusters externos nem crie recursos reais em AWS/GCP.
3. **Links Web UI obrigatórios:** Todo script que instalar Argo CD, Grafana, Prometheus ou Kafka UI **deve** dar `echo` no final com o comando de `port-forward`, o link `http(s)://localhost:PORT` e as credenciais.
4. **Determinismo:** Sempre crie arquivos nos caminhos exatos especificados abaixo.
5. **Sem refatoração fora do escopo:** Altere somente os arquivos da micro-fase atual.
6. **Saída curta:** Ao concluir uma micro-fase, responda apenas com:
   * Arquivos criados/alterados
   * Comando de validação executado (ou instrução manual)
   * Status: `[PASS]` ou `[FAIL]`

---

## 4. Estrutura de Diretórios Alvo

```text
system-design-lab/
├── README.md
├── docs/
│   ├── 00-requirements-and-math.md
│   └── 01-tradeoffs-script.md
├── scripts/
│   ├── 00-setup-k3d-clusters.sh
│   ├── 01-install-workload-stack.sh
│   ├── 02-install-layer0-stack.sh
│   └── 03-open-web-uis.sh
├── v1-monolith/
│   ├── schema.sql
│   └── docker-compose.yml
├── v2-kafka-event-driven/
│   ├── k8s/
│   │   ├── kafka-kraft.yaml
│   │   ├── kafka-ui.yaml
│   │   └── redis.yaml
│   ├── topics.sh
│   └── producer-contract.json
├── v3-resilience-k8s/
│   ├── sql/
│   │   └── idempotency.sql
│   ├── k8s/
│   │   ├── consumer-deployment.yaml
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

### FASE 0: Bootstrap, Requisitos e Clusters k3d Isolados

#### Micro-fase 0.1 — Criar estrutura base de pastas
* **Ação:** Criar todos os diretórios listados na Seção 4.
* **CHECK:** `find system-design-lab -maxdepth 3 -type d` deve listar todas as pastas.

#### Micro-fase 0.2 — Gerar `docs/00-requirements-and-math.md`
* **Ação:** Escrever documento contendo exatamente:
  * Requisitos Funcionais: ingestão de transações, consulta de saldo, ordenação estrita FIFO por `account_id`.
  * Requisitos Não-Funcionais: alta disponibilidade, consistência eventual na leitura, idempotência (*at-least-once* → *exactly-once* lógico).
  * Fora de escopo: AML/compliance, autenticação externa, UI de notificações.
  * Matemática de escala:
    * 50M usuários ativos × 4 tx/dia = 200M tx/dia
    * Pico = 10.000 TPS (leitura 5× = 50.000 RPS)
    * Payload médio = 500 bytes
    * Volume diário = `100 GB/dia` bruto; ingestão de pico = `5 MB/s`
    * Conclusão: gargalo **não** é banda de rede, mas **lock contention no DB**, **ordenação por conta** e **falhas de dependências**.
* **CHECK:** Arquivo existe e contém os 5 números acima.

#### Micro-fase 0.3 — Gerar `scripts/00-setup-k3d-clusters.sh`
* **Ação:** Criar script bash executável que:
  1. Garante `sysctl` básico para Kafka/K8s (`fs.inotify.max_user_instances=512`, `fs.inotify.max_user_watches=524288`).
  2. Cria rede Docker compartilhada `platform-lab` (com `|| true` para idempotência).
  3. Cria cluster de Camada Zero: `k3d cluster create layer0-mgmt --network platform-lab --agents 1 --k3s-arg "--disable=traefik@server:0"`.
  4. Cria cluster de Workload: `k3d cluster create workload-app --network platform-lab --agents 2 --k3s-arg "--disable=traefik@server:0"`.
  5. Imprime aviso de uso do DNS interno `https://k3d-workload-app-server-0:6443` para comunicação Crossplane → Workload.
* **CHECK:** `bash -n system-design-lab/scripts/00-setup-k3d-clusters.sh` retorna código 0.

---

### FASE 1: V1 — Baseline Síncrona (Docker Compose)

#### Micro-fase 1.1 — Gerar `v1-monolith/schema.sql`
* **Ação:** Criar tabelas SQL simples (`accounts` e `transactions`) em PostgreSQL:
  * `accounts(account_id UUID PRIMARY KEY, balance NUMERIC(18,2) NOT NULL, updated_at TIMESTAMPTZ)`
  * `transactions(tx_id UUID PRIMARY KEY, account_id UUID REFERENCES accounts(account_id), amount NUMERIC(18,2) NOT NULL, created_at TIMESTAMPTZ)`
* **CHECK:** Sintaxe SQL válida sem erros de vírgula ou tipo.

#### Micro-fase 1.2 — Gerar `v1-monolith/docker-compose.yml`
* **Ação:** Definir serviço `postgres:16-alpine` expondo porta `5432`, com volume nomeado e montagem de `schema.sql` em `/docker-entrypoint-initdb.d/`.
* **CHECK:** YAML válido com `services.postgres.image`.

---

### FASE 2: V2 — Escala Event-Driven com Apache Kafka + Kafka UI no `workload-app`

#### Micro-fase 2.1 — Gerar `scripts/01-install-workload-stack.sh`
* **Ação:** Script bash executável apontando para `--kube-context k3d-workload-app` que instala:
  * Namespace `kafka` + Strimzi Kafka Operator (`https://strimzi.io/install/latest?namespace=kafka`).
  * Namespace `keda` + Helm `kedacore/keda`.
  * Namespace `monitoring` + Helm `prometheus-community/kube-prometheus-stack`.
  * Namespace `payments` para aplicação e consumers.
  * Ao final, **obrigatoriamente** imprime os links Web UI de **Grafana** (`http://localhost:3000`), **Prometheus** (`http://localhost:9090`) e **Kafka UI** (`http://localhost:8081`) com os comandos de `port-forward` e credenciais.
* **CHECK:** `bash -n system-design-lab/scripts/01-install-workload-stack.sh` retorna código 0 e contém `localhost:3000`, `localhost:9090` e `localhost:8081`.

#### Micro-fase 2.2 — Gerar `v2-kafka-event-driven/producer-contract.json`
* **Ação:** Criar exemplo de payload JSON contendo:
  * `tx_id` (UUID v4)
  * `account_id` (string — **Partition Key obrigatória**)
  * `amount` (number)
  * `currency` (`"BRL"`)
  * `timestamp` (ISO-8601)
  * `schema_version` (`1`)
* **CHECK:** JSON válido (`python3 -m json.tool`).

#### Micro-fase 2.3 — Gerar `v2-kafka-event-driven/topics.sh`
* **Ação:** Script bash executável criando os tópicos abaixo (`replication-factor=3`, `min.insync.replicas=2` em variáveis no topo para override local):
  * `transaction-events` (128 partições em prod / parametrizável)
  * `transaction-retry-5s` (16 partições)
  * `transaction-retry-30s` (16 partições)
  * `transaction-dlq` (8 partições)
* **CHECK:** `bash -n system-design-lab/v2-kafka-event-driven/topics.sh` retorna código 0.

#### Micro-fase 2.4 — Gerar `v2-kafka-event-driven/k8s/kafka-kraft.yaml`, `kafka-ui.yaml` e `redis.yaml`
* **Ação:**
  * `kafka-kraft.yaml`: Custom Resource Strimzi (`kafka.strimzi.io/v1beta2`) em modo KRaft (sem ZooKeeper) no namespace `kafka`.
  * `kafka-ui.yaml`: `Deployment` + `Service` (`provectuslabs/kafka-ui:latest` ou `ghcr.io/kafbat/kafka-ui:latest`) no namespace `kafka`, porta `8080`, apontando para o bootstrap service do Strimzi.
  * `redis.yaml`: `Deployment` + `Service` de `redis:7-alpine` no namespace `payments` para cache de idempotência.
* **CHECK:** Todos os 3 arquivos são YAML válidos e `kafka-kraft.yaml` não contém `zookeeper`.

---

### FASE 3: V3 — Resiliência, Idempotência e Day-2 Operations no `workload-app`

#### Micro-fase 3.1 — Gerar `v3-resilience-k8s/sql/idempotency.sql`
* **Ação:** Criar tabela de deduplicação atômica:
  * `processed_transactions(tx_id UUID PRIMARY KEY, account_id UUID NOT NULL, status VARCHAR(20) NOT NULL, processed_at TIMESTAMPTZ DEFAULT NOW())`
  * Incluir comentário com o fluxo transacional exato:
    1. Redis `SETNX tx_id:status "PROCESSING" EX 30`
    2. `BEGIN`
    3. `INSERT INTO processed_transactions ...` (UNIQUE PK garante *exactly-once* lógico)
    4. `UPDATE accounts SET balance = balance + :amount WHERE account_id = :account_id`
    5. `COMMIT`
    6. Commit manual do offset no Kafka + Redis `SET tx_id:status "COMPLETED"`
* **CHECK:** SQL válido com `PRIMARY KEY` em `tx_id`.

#### Micro-fase 3.2 — Gerar `v3-resilience-k8s/k8s/consumer-deployment.yaml`
* **Ação:** Manifesto `Deployment` (`app: ledger-consumer`) no namespace `payments` contendo obrigatoriamente:
  * `terminationGracePeriodSeconds: 45`
  * `lifecycle.preStop.exec.command: ["/bin/sh", "-c", "sleep 20"]`
  * `topologySpreadConstraints` por `topology.kubernetes.io/zone` (`maxSkew: 1`)
  * Env vars: `KAFKA_ASSIGNOR=CooperativeStickyAssignor`, `KAFKA_AUTO_COMMIT=false`
  * `resources.requests` e `resources.limits` definidos
* **CHECK:** YAML válido com `preStop` e `CooperativeStickyAssignor` presentes.

#### Micro-fase 3.3 — Gerar `v3-resilience-k8s/k8s/keda-scaledobject.yaml`
* **Ação:** Manifesto `keda.sh/v1alpha1` `ScaledObject`:
  * `scaleTargetRef.name: ledger-consumer-deployment`
  * `minReplicaCount: 6`
  * `maxReplicaCount: 128` (nunca maior que o número de partições de `transaction-events`)
  * Trigger `type: kafka` com `lagThreshold: "1000"`
* **CHECK:** `maxReplicaCount` <= `128`.

#### Micro-fase 3.4 — Gerar `v3-resilience-k8s/k8s/pdb.yaml` e `network-policy.yaml`
* **Ação:**
  * `pdb.yaml`: `PodDisruptionBudget` (`policy/v1`) com `minAvailable: "80%"`.
  * `network-policy.yaml`: `NetworkPolicy` zero-trust permitindo tráfego de saída apenas para porta `9092` (Kafka), `5432`/`6432` (PgBouncer/DB) e `6379` (Redis).
* **CHECK:** Ambos os arquivos são YAML válidos.

#### Micro-fase 3.5 — Gerar `v3-resilience-k8s/config/kafka-critical-settings.md`
* **Ação:** Tabela concisa com:
  * Producer: `acks=all`, `enable.idempotence=true`, `compression.type=lz4`, `linger.ms=5`
  * Broker/Topic: `replication.factor=3`, `min.insync.replicas=2`, `unclean.leader.election.enable=false`
  * Consumer: `partition.assignment.strategy=CooperativeStickyAssignor`, `enable.auto.commit=false`
  * Métricas de alerta: `UnderReplicatedPartitions > 0`, `ActiveControllerCount != 1`, `Consumer Lag` por partição, `OOMKilled`.
* **CHECK:** Arquivo criado com os 4 grupos.

---

### FASE 4: V4 — Camada Zero (`layer0-mgmt`: Multi-Cloud Control Plane / IDP)

#### Micro-fase 4.1 — Gerar `scripts/02-install-layer0-stack.sh`
* **Ação:** Script bash executável apontando para `--kube-context k3d-layer0-mgmt` que instala:
  * Namespace `argocd` + Argo CD (`https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml`).
  * Namespace `crossplane-system` + Helm `crossplane-stable/crossplane`.
  * Namespace `external-secrets` + Helm `external-secrets/external-secrets`.
  * Ao final, **obrigatoriamente** imprime o link Web UI do **Argo CD** (`https://localhost:8080`), o comando de `port-forward` e o comando para ler a senha inicial `argocd-initial-admin-secret`.
* **CHECK:** `bash -n system-design-lab/scripts/02-install-layer0-stack.sh` retorna código 0 e contém `https://localhost:8080`.

#### Micro-fase 4.2 — Gerar `v4-layer0-control-plane/crossplane/xrd-database.yaml`
* **Ação:** Criar `CompositeResourceDefinition` (`apiextensions.crossplane.io/v1`):
  * `group: platform.nu.internal`
  * `names.kind: XDatabase`
  * `claimNames.kind: Database`
  * Schema `v1alpha1` com apenas 3 campos obrigatórios expostos para Devs:
    * `type` (enum: `postgres`)
    * `size` (enum: `small`, `medium`, `large`)
    * `cloud` (enum: `aws`, `gcp`)
  * Regra de governança: `writeConnectionSecretToRef` obrigatório.
* **CHECK:** YAML válido com `claimNames.kind: Database`.

#### Micro-fase 4.3 — Gerar `v4-layer0-control-plane/crossplane/composition-aws-rds.yaml`, `composition-gcp-sql.yaml` e `providerconfig-local.yaml`
* **Ação:**
  * `composition-aws-rds.yaml`: label `provider: aws`, mapeando para `RDSInstance` com backup automático obrigatório, criptografia (`storageEncrypted: true`) e tags de custo (`cost-center`, `owner`).
  * `composition-gcp-sql.yaml`: label `provider: gcp`, mapeando para Cloud SQL Postgres com backup habilitado e labels de custo equivalentes.
  * `providerconfig-local.yaml`: exemplo comentado de `ProviderConfig` apontando para o cluster `workload-app` via DNS interno Docker (`https://k3d-workload-app-server-0:6443`) usando `Secret` injetada pelo ESO.
* **CHECK:** `composition-*` referenciam `compositeTypeRef.kind: XDatabase` e `providerconfig-local.yaml` contém `k3d-workload-app-server-0`.

#### Micro-fase 4.4 — Gerar `v4-layer0-control-plane/crossplane/claim-example.yaml`
* **Ação:** Criar `Claim` (`kind: Database`) minimalista para o time de Produto (sem VPC, IAM ou Security Group):
  * `spec.parameters.type: postgres`
  * `spec.parameters.size: medium`
  * `spec.parameters.cloud: aws`
* **CHECK:** Não contém campos de rede/IAM expostos ao dev.

#### Micro-fase 4.5 — Gerar `v4-layer0-control-plane/gitops/argocd-application.yaml`
* **Ação:** Manifesto `argoproj.io/v1alpha1` `Application` sincronizando o repositório Git da plataforma com `automated.prune: true` e `automated.selfHeal: true` (garantindo zero `kubectl apply` manual).
* **CHECK:** `selfHeal: true` presente.

#### Micro-fase 4.6 — Gerar `v4-layer0-control-plane/secrets/external-secret-provider.yaml`
* **Ação:** Manifesto `external-secrets.io/v1beta1` `ExternalSecret` buscando credenciais do Vault para injetar no `ProviderConfig` do Crossplane na Camada Zero.
* **CHECK:** Referência explícita ao `SecretStore` / Vault sem credenciais em texto claro.

---

### FASE 5: Utilitário de Web UIs, Documentação Final e Roteiro de Fala

#### Micro-fase 5.1 — Gerar `scripts/03-open-web-uis.sh`
* **Ação:** Criar script bash executável que imprime os links de todas as Web UIs (**Argo CD**, **Grafana**, **Prometheus** e **Kafka UI**), a senha inicial do Argo CD e inicia os `port-forward` em background com `trap "kill 0" EXIT` para encerrar tudo limpo com `Ctrl+C`.
* **CHECK:** `bash -n system-design-lab/scripts/03-open-web-uis.sh` retorna código 0 e contém as 4 URLs (`8080`, `3000`, `9090`, `8081`).

#### Micro-fase 5.2 — Gerar `docs/01-tradeoffs-script.md`
* **Ação:** Consolidar um resumo de 1 página em inglês/português com:
  * **V1 → V2:** Por que sair do síncrono para Kafka (`HTTP 202`, `Account_ID` como partition key).
  * **V2 → V3:** Como garantir *exactly-once* lógico, retry não-bloqueante e graceful shutdown no K8s.
  * **V3 → V4:** Por que **Crossplane (reconciliação contínua / pull)** em Camada Zero isolada reduz *blast radius* e carga cognitiva em comparação ao Terraform (push).
* **CHECK:** Contém as 3 transições (`V1->V2`, `V2->V3`, `V3->V4`).

#### Micro-fase 5.3 — Gerar `README.md`
* **Ação:** Índice rápido com links para todas as pastas, ordem de execução dos scripts (`00` → `01` → `02` → `03`), a **tabela completa de Web UIs** (URL + credenciais) e checklist de validação final.
* **CHECK:** Todas as pastas de `v1` a `v4`, `scripts/` e `docs/` linkadas e tabela de Web UIs presente.

---

## 6. Prompt de Inicialização para o Qwen4 (Modo Swift)

Copie e cole exatamente o comando abaixo ao iniciar o agente:

```text
Leia agents_v2_k3d_webui.md e execute APENAS a Fase 0 (Micro-fases 0.1, 0.2 e 0.3).
Respeite exatamente os caminhos de arquivo, exiba links de Web UI quando aplicável e valide o CHECK de cada micro-fase.
Responda apenas com: arquivos criados, resultado do CHECK e status [PASS]/[FAIL].
```