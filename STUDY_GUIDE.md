# Guia de Evolução Arquitetural (V1 → V2 → V3 → V4)

Roteiro de estudo consolidando os dois cenários (Event-Driven/Kafka puro e Plataforma Kubernetes/Kafka Day-2), os quatro quadros e os trade-offs de cada estágio.

## Cenário 1: High-Scale Transaction Ledger & Aggregator (Event-Driven + Kafka)

**Quadro 1:** Evolução V1 (Baseline Síncrona) → V2 (Escala Event-Driven com Kafka)
**Quadro 2:** V3 — Resiliência, Idempotência e Tratamento de Falhas

### Requisitos e Matemática

Nunca desenhe antes de alinhar o escopo. Defina ordenação estrita por conta (Account_ID), consistência eventual na leitura e o que está fora de escopo (AML, UI de notificação).

Contas de padaria: 50M usuários ativos × 4 tx/dia = 200M tx/dia → pico de ~10k TPS. Com 500 bytes/evento: ~100 GB/dia (5 MB/s). Conclusão: banda não é o gargalo; os gargalos reais são contenção de lock no banco, ordenação por conta e falhas de rede/dependências.

### V1 Baseline

Fluxo síncrono: Client → API Gateway → Monolithic Ledger → PostgreSQL (ACID) → Notification HTTP.

Onde quebra: exaustão de pool de conexões se a notificação atrasar, row lock contention em contas quentes e latência P99 > 1.5s.

### V2 Escala Kafka

Ingress Service valida schema, gera tx_id, publica no tópico transaction-events e responde HTTP 202 Accepted em ~15ms.

Chave de partição: Account_ID (garante FIFO dentro da partição enquanto escala horizontalmente para 128–256 partições).

Consumer Groups desacoplados: ledger-processors, notifications e analytics-aggregator (Flink/Kafka Streams).

Trade-off explícito (UX): consistência eventual no backend compensada por atualização otimista/WebSocket no app.

### V3 Resiliência & Idempotência

Exactly-once lógico: Redis SETNX tx_id:status 'PROCESSING' + transação atômica no DB com UNIQUE constraint em tx_id antes do commit manual do offset no Kafka.

Retry não-bloqueante: nunca dar sleep na partição. Publicar em transaction-retry-5s → retry-30s → transaction-dlq (alerta SRE via PagerDuty).

Graceful degradation: Circuit Breaker aberto mantém ingestão no Kafka e serve saldo em modo read-only via cache.

## Cenário 2: Plataforma Kubernetes + Kafka em Produção (Day-2 Operations)

**Quadro 3:** V1 (Deploy Básico K8s) → V2 (Topologia Multi-AZ com Strimzi, KEDA e PgBouncer)
**Quadro 4:** Operações Day-2, Resiliência, Storage, Rede e Observabilidade em K8s

Por que a V1 em K8s quebra: 1 broker em 1 única AZ (SPOF), HPA escalando por CPU (quando o consumer pode estar travado em I/O de banco com lag explodindo) e saturação direta de conexões no PostgreSQL sem pooler.

### V2 Multi-AZ com Strimzi + KRaft

StatefulSets espalhados em 3 AZs (TopologySpreadConstraints), Replication Factor = 3, min.insync.replicas = 2, acks=all e Rack Awareness (reduz custo de tráfego cross-AZ).

KEDA escalando consumers por Kafka Consumer Lag (limitado ao número máximo de partições).

PgBouncer multiplexando conexões efêmeras dos pods para o banco.

### Day-2 Operations

Rebalance sem travar tudo: CooperativeStickyAssignor (evita stop-the-world durante deploys/scale).

Graceful Shutdown: preStop hook + tratamento de SIGTERM → finaliza batch atual → faz commit manual do offset → consumer.close().

Proteção contra eviction: PodDisruptionBudget (minAvailable: 80%).

Isolamento e segurança: NetworkPolicies zero-trust + mTLS via Service Mesh.

### Cola Rápida de Artefatos & Configurações Críticas

KEDA ScaledObject (gatilho por Lag): lagThreshold: "1000", minReplicaCount: 6, maxReplicaCount: 128 (nunca maior que o número de partições).

Producer: acks=all, enable.idempotence=true, compression.type=lz4, linger.ms=5.

Broker / Topic: replication.factor=3, min.insync.replicas=2, unclean.leader.election.enable=false.

Consumer: partition.assignment.strategy=CooperativeStickyAssignor, enable.auto.commit=false.

### Métricas de Ouro (Prometheus / OpenTelemetry)

UnderReplicatedPartitions (URP > 0) → risco de perda de dados ou falha de disco/rede.

ActiveControllerCount != 1 → risco de split-brain.

Consumer Lag por partição → detecção de hot partitions e sinal do KEDA.

OOMKilled / saturação do pool de banco → saúde dos pods e conexões.

## V4: Control Plane Multi-Cloud (Camada Zero)

A estrutura de Plataforma (XRD/Composition) vs. Produto (Claim/XRC) conversa direto com Team Topologies (X-as-a-Service e redução de carga cognitiva). Três argumentos de arquitetura:

1. **Por que Crossplane na Camada Zero em vez de Terraform no CI/CD?**
Terraform (Push / Eventual): roda no pipeline, cria a infraestrutura e esquece ela até o próximo apply. Drift manual fica escondido até o próximo deploy. Crossplane (Pull / Reconciliation Loop contínuo): vigia as APIs das nuvens o tempo todo; drift ou alteração manual não autorizada é reconciliada de volta ao estado desejado no Git. O Claim (XRC) é uma API Kubernetes nativa — o dev não precisa saber HCL nem esperar esteira de aprovação de infra.

2. **Isolamento de Blast Radius (por que o cluster de gerenciamento é dedicado).**
Se um cluster de workload sofrer falha grave ou for destruído, o Management Cluster continua vivo em um domínio de falha separado — pronto para reprovisionar o cluster de aplicação a partir do Git em minutos. As credenciais de nuvem (ProviderConfig) ficam restritas à Camada Zero (injetadas via External Secrets Operator / Vault), e os clusters de aplicação recebem apenas as connection strings finais de forma segura.

3. **Onde o V4 pode quebrar (e como mitigar).**
Rate Limiting das APIs de nuvem: com centenas de XRCs reconciliando, o Crossplane pode bater no limite de chamadas. Mitigação: ajustar o poll-interval dos Providers e segmentar Management Clusters por unidade de negócio ou região. Acoplamento de versão do Provider: atualizar um Provider pode afetar dezenas de Compositions. Mitigação: versionar as XRDs (v1alpha1, v1beta1, v1) e promover mudanças em anéis (dev → staging → prod) via GitOps.

### Evolução em uma frase

"Do monolito síncrono ao Control Plane Multi-Cloud: a aplicação sobrevive a falhas em runtime (V3), e a Camada Zero separa Control Plane de Data Plane — platform teams governam segurança e compliance uma vez via Crossplane XRDs, enquanto product squads self-serve infraestrutura multi-cloud via GitOps claims, com correção contínua de drift e zero carga cognitiva de VPC/IAM."