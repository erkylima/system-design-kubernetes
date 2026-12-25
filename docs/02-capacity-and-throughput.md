# Capacidade & Throughput por Estágio (só o que foi medido)

Alvo de escala: **200M tx/dia, pico 10.000 TPS, 50.000 RPS de leitura, 5 MB/s de ingestão**.
Orçamento local do lab V1: **4 vCPU / 8 GB** (compose com `deploy.resources.limits`).

| Versão | Compute (Vertical) | Throughput (Vertical) | Usuários Simultâneos (Vertical)* | Compute (Horizontal / Prod) | Throughput (Horizontal) | Usuários Simultâneos (Horizontal)* |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **V1** | api 1 vCPU + PG 1 vCPU; pool **10** (demo) / **20** (pod real) | demo: **60 aceitos/s** (teto do limiter); pod real: **1.084 req/s** (213 writes/s) | demo: ~3 em voo; pod real: ~57 em voo | — (não testado) | — | — |
| **V2** | — (a medir) | — | — | — | — | — |
| **V3** | — (a medir) | — | — | — | — | — |
| **V4** | — (a medir) | — | — | — | — | — |

\* **Usuários simultâneos** = requisições em voo **sem shed**. TPS ≠ usuários: a conversão depende da ação por usuário. Ex.: 60 TPS com 1 escrita a cada 10s ≈ 600 usuários ativos; a 1 escrita/min ≈ 3.600. Nas amostras abaixo o perfil é 20% escrita / 80% leitura, então 1.084 req/s ≈ 213 writes/s ≈ 2.130 usuários que escrevem a cada 10s.

## Amostras medidas (25/12/2026, k6 10→100 VUs, 50s, delta exato no Postgres)

| | **A — demo** | **A′ — demo, gateway corrigido** | **B — pod real** |
| :--- | :--- | :--- | :--- |
| Config | pool 10, hold 100ms, limiter 60 r/s, `worker_processes auto` | igual, `worker_processes 1` | pool 20, sem hold, sem limiter |
| Ofertadas | 553.638 (11.073/s) | 757.689 (15.145/s) | 54.198 (1.084/s) |
| Aceitas | 3.010 (**60,2/s**) | 2.992 (**59,8/s**) | 54.198 (**1.084/s**) |
| Shed 429 | 550.628 (**99,45%**) | 754.697 (99,6%) | 0 |
| Delta de transações (DB) | **573** (+5.730,00) | **649** (+6.490,00) | **10.664** (+106.640,00) |
| `write_201_ms` | med 176,6 / p95 184,1 ms | med **113,1** / p95 167,0 ms | med 73,3 / p95 400,7 ms |
| `read_200_ms` | med 70,5 / p95 81,4 ms | med **11,2** / p95 63,1 ms | med 40,2 / p95 90,3 ms |
| `other_err_count` | 0 | 0 | 0 |

A′ isola **uma** variável (workers do nginx): a escrita cai de 176,6 → 113,1 ms, perto do serviço real de ~107 ms, e a leitura de 70,5 → 11,2 ms. A→B muda três variáveis (pool, hold, limiter) e por isso só compara config, não causa.

## Evidência de gargalo (coleta simultânea ao k6)

| | A — demo | B — pod real |
| :--- | :--- | :--- |
| `v1-api` CPU (limite 1 vCPU) | ~9% | — |
| `v1-api-real` CPU (limite 1 vCPU) | — | **103–104%** (saturado) |
| `v1-gateway` CPU (limite 0,5) | ~53% | ~53% (A′) / 0% (B) |
| `v1-gateway` CFS throttle (`cpu.stat`) | **2137/2321 períodos (92%)**, `throttled_usec` 731s | A′: **462/508 (91%)**, 22,1s |
| `v1-api` CPU (limite 1) | ~9% (`nr_throttled` 1/3801) | ~9% |
| `v1-postgres` CPU (limite 1) | 1,5–5% | 27–34% |
| `pg_stat_activity` waits | só `Client/ClientRead` (ocioso) — **zero `Lock`** | `Lock/tuple` **8–16**, `Lock/transactionid` 1–2, `IO/WALSync` 1 |

Leitura honesta:
- **A/A′**: nem API (~9%, sem throttle) nem Postgres (1,5–5%) saturam, e o pool está ocioso (`ClientRead`). A latência inflada vem do **throttle CFS do gateway**: `worker_processes auto` cria 16 workers num quota de 0,5 vCPU. Com `worker_processes 1` a leitura cai 70,5→11,2 ms, mas o quota continua estourado (91% dos períodos) porque a oferta sobe para 15k req/s — o teto de 60 aceitos/s é o **limiter**.
- **B**: o limite de **1 vCPU da API** está saturado (103%) e o Postgres não (27–34%). Há contention de hot row (`Lock/tuple` 8–16), mas é secundária — "o gargalo é a hot row, não o pool" era hipótese; a medição mostra CPU da API primeiro.
- `limit_req` está com **`nodelay`**: o burst passa na hora e o excedente é 429 — o nginx não enfileira.
- Opção não testada: subir o limite do gateway para 1 vCPU (total 3,5 de 4 vCPU do orçamento) para tirar o throttle da medição.

## Aritmética do pool (corrigida)

- Serviço de escrita no demo ≈ **107 ms** (≈7 ms de DB + 100 ms do hold). Teto para escrita pura: `10 ÷ 0,107 ≈ 93 TPS` (não ~65).
- Perfil 80% leitura (~2 ms) / 20% escrita (~107 ms): retenção média ponderada `0,8×0,002 + 0,2×0,107 ≈ 23 ms` → teto `10 ÷ 0,023 ≈ 435 req/s`. O ~60 medido em A é o **limiter**, não esse teto.
- Regra de dimensionamento: `instâncias × pool ≤ max_connections`; o pool é **client-side** (na API), `max_connections` é server-side.

## Regras de durability (V2 em diante)

- **`synchronous_commit=off` não é seguro "via Kafka replay".** O `COMMIT` é confirmado antes do `fsync` do WAL; se o worker avança o offset e o Postgres cai na janela (~centenas de ms), a transação some e o offset já passado impede o re-play → **perda silenciosa**. Em ledger financeiro, manter `synchronous_commit=on` (ou `on` + idempotência na reinserção).
- **IOPS de `r7g.2xlarge` (8 vCPU / 64 GB)**: vêm do **volume EBS anexado** (`gp3`/`io2`), não da família da instância.
- **`helm v4.3.3`**: as flags de `install/upgrade` de Strimzi, KEDA e Crossplane precisam ser conferidas na Fase 2/4 (não assumido compatível).

## O que quebra em 10× na V1

- Pool 10 com hold síncrono: teto ~93 TPS de escrita pura; o limiter de 60 r/s já corta antes.
- Hot row: `Lock/tuple` já aparece com 213 writes/s; 10× isso serializa e a fila de lock domina.
- Horizontal: PG single-node + hot row → motiva V2 (borda stateless + Kafka no meio).