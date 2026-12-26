# Capacidade & Throughput por Estágio (só o que foi medido)

Alvo de escala: **200M tx/dia, pico 10.000 TPS, 50.000 RPS de leitura, 5 MB/s de ingestão**.
Orçamento local do lab V1: **4 vCPU / 8 GB** (compose com `deploy.resources.limits`).

| Versão | Compute (Vertical) | Throughput (Vertical) | Usuários Simultâneos (Vertical)* | Compute (Horizontal / Prod) | Throughput (Horizontal) | Usuários Simultâneos (Horizontal)* |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **V1** | api 1 vCPU + gateway 1 vCPU + PG 1 vCPU; pool **10** (demo) / **20** (pod real) | demo: **60 aceitos/s** (teto do limiter; write p95 114 ms, read p95 11,7 ms); pod real: **1.084 req/s** (213 writes/s) | demo: ~3 em voo; pod real: ~57 em voo | — (não testado) | — | — |
| **V2** | ingress 2 réplicas; worker 1 (KEDA até 12); PG 1 vCPU | hot: **628 r/s** (p95 378 ms); dist: **583 r/s** (p95 400 ms) | ~200 em voo (k6) | worker escala por lag (1→6 medido) | — | — |
| **V3** | ingress 2×500m; PG 1 vCPU; redis 250m (limites por pod) | não isolado (workers escalam durante a carga) | ~200 em voo (k6) | **workers 1→12 (KEDA, alvo 150/100)** | dist **619 r/s** / hot **665 r/s** (com 12 workers) | ~200 em voo (k6) |
| **V4** | — (a medir) | — | — | — | — | — |

\* **Usuários simultâneos** = requisições em voo **sem shed**. TPS ≠ usuários: a conversão depende da ação por usuário. Ex.: 60 TPS com 1 escrita a cada 10s ≈ 600 usuários ativos; a 1 escrita/min ≈ 3.600. Nas amostras abaixo o perfil é 20% escrita / 80% leitura, então 1.084 req/s ≈ 213 writes/s ≈ 2.130 usuários que escrevem a cada 10s.

## Amostras medidas (25/12/2026, k6 10→100 VUs, 50s, delta exato no Postgres)

| | **A — demo (gateway 0,5 / auto)** | **A′ — demo (1 worker)** | **A″ — demo (1 worker + 1 vCPU)** | **B — pod real** |
| :--- | :--- | :--- | :--- | :--- |
| Config | pool 10, hold 100ms, limiter 60 r/s | + `worker_processes 1` | + gateway 1 vCPU | pool 20, sem hold, sem limiter |
| Ofertadas | 553.638 (11.073/s) | 757.689 (15.145/s) | 1.380.907 (27.586/s) | 54.198 (1.084/s) |
| Aceitas | 3.010 (**60,2/s**) | 2.992 (**59,8/s**) | 3.010 (**60,1/s**) | 54.198 (**1.084/s**) |
| Shed 429 | 550.628 (99,45%) | 754.697 (99,6%) | 1.377.897 (99,78%) | 0 |
| Delta de transações (DB) | **573** (+5.730,00) | **649** (+6.490,00) | **591** (+5.910,00) | **10.664** (+106.640,00) |
| `write_201_ms` | med 176,6 / p95 184,1 ms | med 113,1 / p95 167,0 ms | med **109,1** / p95 **114,2** ms | med 73,3 / p95 400,7 ms |
| `read_200_ms` | med 70,5 / p95 81,4 ms | med 11,2 / p95 63,1 ms | med **6,7** / p95 **11,7** ms | med 40,2 / p95 90,3 ms |
| `shed_429_ms` | med 0,22 ms | med 1,77 ms | med 1,96 ms | — |
| `other_err_count` | 0 | 0 | 0 | 0 |

A″ é a leitura limpa da V1 demo: escrita **med 109,1 ms** = serviço real (~100 ms de hold + ~9 ms de DB) e leitura **med 6,7 ms**. Os 60 aceitos/s são o **limiter** em todas as três variantes. A→B muda três variáveis (pool, hold, limiter) e por isso só compara config, não causa.

## Evidência de gargalo (coleta simultânea ao k6)

| | A (0,5 / auto) | A′ (1 worker) | A″ (1 worker + 1 vCPU) | B |
| :--- | :--- | :--- | :--- | :--- |
| `v1-gateway` CPU | ~53% de 0,5 | ~53% de 0,5 | ~109% de 1,0 | 0% |
| `v1-gateway` CFS throttle | **2137/2321 (92%)**, 731s | **462/508 (91%)**, 22,1s | **13/511 (2,5%)**, 0,18s | — |
| `v1-api` CPU (limite 1) | ~9% (`nr_throttled` 1/3801) | ~9% | ~9% | **103–104%** |
| `v1-postgres` CPU (limite 1) | 1,5–5% | 1,5–5% | 1,6–7% | 27–34% |
| `pg_stat_activity` waits | só `ClientRead` — **zero `Lock`** | só `ClientRead` | só `ClientRead` | `Lock/tuple` **8–16/20**, `Lock/transactionid` 1–2, `IO/WALSync` 1 |

Leitura honesta:
- **A → A″**: nem API (~9%, sem throttle) nem Postgres saturam, e o pool está ocioso (`ClientRead`). A latência inflada era **throttle CFS do gateway** (16 workers num quota de 0,5 vCPU); com 1 worker + 1 vCPU o throttle cai para 2,5% e a escrita passa a medir o serviço real (109 ms). O teto de 60 aceitos/s é o **limiter**.
- **B**: dois gargalos coexistentes — **CPU da API saturada** (103% de 1 vCPU, Postgres só 27–34%) e **contenção de hot row** (`Lock/tuple` 8–16 de 20 backends). "O gargalo é a hot row, não o pool" era hipótese; a medição coloca a CPU da API primeiro.
- `limit_req` está com **`nodelay`**: o burst passa na hora e o excedente é 429 — o nginx não enfileira.
- Orçamento de limites agora: pg 1 + api 1 + api-real 1 + gateway 1 + web 0,5 = **4,5 vCPU** (o orçamento declarado era 4; `v1-api-real` é um container extra para a amostra B).

## Aritmética do pool (corrigida)

- Serviço de escrita no demo ≈ **107 ms** (≈7 ms de DB + 100 ms do hold). Teto para escrita pura: `10 ÷ 0,107 ≈ 93 TPS` (não ~65).
- Perfil 80% leitura (~2 ms) / 20% escrita (~107 ms): retenção média ponderada `0,8×0,002 + 0,2×0,107 ≈ 23 ms` → teto `10 ÷ 0,023 ≈ 435 req/s`. O ~60 medido em A é o **limiter**, não esse teto.
- Regra de dimensionamento: `instâncias × pool ≤ max_connections`; o pool é **client-side** (na API), `max_connections` é server-side.

## Regras de durability (V2 em diante)

- **`synchronous_commit=off` não é seguro "via Kafka replay".** O `COMMIT` é confirmado antes do `fsync` do WAL; se o worker avança o offset e o Postgres cai na janela (~centenas de ms), a transação some e o offset já passado impede o re-play → **perda silenciosa**. Em ledger financeiro, manter `synchronous_commit=on` (ou `on` + idempotência na reinserção).
- **IOPS de `r7g.2xlarge` (8 vCPU / 64 GB)**: vêm do **volume EBS anexado** (`gp3`/`io2`), não da família da instância.
- **`helm v4.3.3`**: as flags de `install/upgrade` de Strimzi, KEDA e Crossplane precisam ser conferidas na Fase 2/4 (não assumido compatível).

## V2 — Event-Driven medido (26/12/2026, k6 10→200 VUs, delta exato no Postgres)

Stack: Strimzi 1.4.0 KRaft (3 brokers dual-role, 12 partições, RF 3, `min.insync.replicas=2`, `auto.create.topics.enable=false`), PgBouncer `pool_mode=transaction` (`MAX_DB_CONNECTIONS=25`), KEDA 2.21.2 (`lagThreshold=300`, máx 12 = partições), ingress-api 2 réplicas (producer `acks=all` + idempotence, key = `account_id`, `flush(10)` antes do 202), ledger-worker com micro-batch 200 e offset commit **depois** do COMMIT.

| | **hot (mesma conta)** | **dist (1000 contas)** | **burst 400 VUs** |
| :--- | :--- | :--- | :--- |
| Requisições | 40.831 | 37.905 | 31.129 |
| 202 / erros | 40.831 / **0** | 37.905 / **0** | 31.129 / **0** |
| `accepted_202_ms` p95 / med | **378,5** / 209,3 ms | **399,9** / 225,4 ms | **872,2** / 620,6 ms |
| Vazão | **628 r/s** | **583 r/s** | **566 r/s** |
| Delta de transações (DB) | **40.831** (exato) | **37.905** (exato) | **31.129** (exato) |
| Réplicas do worker | 1 | 1 | 1 |
| Lag (pico → final) | não amostrado → 0 | 222 → 0 | 225 → 0 |

Leitura honesta:
- **O teto não é o consumer.** Com 1 worker o lag pico ficou em 222–225 (< 300) e drenou para 0; o worker usou ~0,97 s de CPU em 65 s e o Postgres ~12,1 s. O gargalo medido é o caminho síncrono do producer (`flush(10)` + `acks=all`), que segura o p95 em ~380–400 ms.
- **KEDA só dispara acima do threshold.** Com `lagThreshold=300` o alvo chegou a 295 e não cruzou → 1 réplica. Num teste com `lagThreshold=100` o escalonamento disparou (1→3→6 réplicas) e o lag chegou a 12.800 antes de drenar para 0. O threshold é a alavanca, não o tamanho da fila.
- **At-least-once tem custo medido.** O banco tem **359.699** linhas para **359.299** mensagens no tópico → **400 linhas duplicadas**, reprocessadas nos rebalances do `cooperative-sticky` durante o scale-up. Offset commit após o COMMIT evita perda, não duplicata — é o que a Fase 3 (`UNIQUE(tx_id)`) endereça.
- **PgBouncer absorve as réplicas.** `pg_stat_activity` mostra só `ClientRead` (5 conexões) e zero `Lock`, mesmo com o worker escalado.

## V3 — Resiliência medida (26/12/2026, k6 10→200 VUs, delta exato no Postgres)

Stack: `UNIQUE(tx_id)` + Redis fast-path (`SET NX`), cadeia retry-5s/retry-30s/DLQ com headers (`error_reason`, `original_topic`, `retry_count`, `failed_at`), circuit breaker (5 falhas → abre 15s → `consumer.pause()`), KEDA `lagThreshold=100` (máx 12), PDB `maxUnavailable=1`, NetworkPolicy (kafka/pg/redis), Prometheus+Grafana (RBAC kubernetes SD, 15 targets UP).

| | **3.E dist (1000 contas)** | **3.E hot (mesma conta)** |
| :--- | :--- | :--- |
| Requisições / aceitos | 86.800 / **43.400 (0 erros)** | 93.208 / **46.604 (0 erros)** |
| Vazão | **619 r/s** | **665 r/s** |
| p95 geral / `read_200_ms` | **189,9** / 184,9 ms | **175,9** / 171,9 ms |
| Delta de transações (DB) | **+43.400 (exato)** | **+46.604 (exato)** |
| Delta `idempotent_keys` / saldos | +43.400 / +455.700,00 | +46.604 / +489.342,00 |
| Réplicas do worker | **1→12** (KEDA) | 12 (estável) |
| Lag final | 0 | 0 |

Leitura honesta:
- **Exactly-once lógico comprovado.** Restart de pod **sob carga** (rollout) + at-least-once → delta exato = aceitos: **0 duplicatas, 0 perdas** (UNIQUE absorve o re-play; Redis é só fast-path).
- **Idempotência em camadas.** 3.A: 5× mesmo `tx_id` → +1 tx, hits redis=9; `DEL` da chave redis → reenvio → hit `source="db"` (UNIQUE arbitra). 3.B: poison pill → DLQ com headers; 50 válidas → +50 tx.
- **Retry/DLQ comprovado.** 3.C: cadeia rc≤3→retry-5s, rc≤6→retry-30s, rc7→DLQ; tx injetado chegou ao DLQ; sem loop de rebalance (`max.poll.interval.ms=600000`). 3.D: breaker abre ~8s (5 falhas), fecha ~28s (15s); `db_errors_total` 6; pausa sem perda (lag drenou).
- **Graceful shutdown evidenciado.** Logs do pod encerrado: "shutdown: batch finalizado, commitando offsets" → "consumer.close() e producer.flush() concluídos" (preStop 5s + grace 45s).
- **Gargalo medido: CPU do ingress.** Deltas cpu.stat (PRE→POST, dist+hot): ingress `nr_throttled` +1083/+1131 e throttled +72,5s/+16,3s (limit 500m) — o producer síncrono (`flush(10)` + `acks=all`) segura o p95; PG +48,8s usage (+7 throttled), pgbouncer +35,3s (+137), redis +17,3s (+6). Workers com throttling mínimo.
- **NetworkPolicy aplicada de verdade** (k3s): kafka-ui → PG 5432 **bloqueado**; v3-ingress → redis 6379 **permitido**.
- **Observabilidade viva:** 15 targets UP, métricas `idempotency_hit_total`/`retry_published_total`/`dlq_published_total`/`circuit_breaker_state`/`db_errors_total` consultáveis no Prometheus; Grafana health OK; `scripts/03-open-web-uis.sh` serve as três UIs (200).

## O que quebra em 10× na V1

- Pool 10 com hold síncrono: teto ~93 TPS de escrita pura; o limiter de 60 r/s já corta antes.
- Hot row: `Lock/tuple` já aparece com 213 writes/s; 10× isso serializa e a fila de lock domina.
- Horizontal: PG single-node + hot row → motiva V2 (borda stateless + Kafka no meio).