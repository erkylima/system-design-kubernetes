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

| | **A — demo** | **B — pod real** |
| :--- | :--- | :--- |
| Config | pool 10, `SYNC_NOTIFY=true` (hold 100ms), limiter 60 r/s | pool 20, `SYNC_NOTIFY=false`, sem limiter |
| Ofertadas | 553.638 (11.073/s) | 54.198 (1.084/s) |
| Aceitas | 3.010 (**60,2/s**) | 54.198 (**1.084/s**) |
| Shed 429 | 550.628 (**99,45%**) | 0 |
| Delta de transações (DB) | **573** escritas (saldo +5.730,00) | **10.664** escritas (saldo +106.640,00) |
| `write_201_ms` | med 176,6 / **p95 184,1** / max 188,6 ms | med 73,3 / **p95 400,7** / max 1,4 s |
| `read_200_ms` | med 70,5 / **p95 81,4** ms | med 40,2 / **p95 90,3** ms |
| `shed_429_ms` | med 0,22 ms | — |
| `other_err_count` | 0 | 0 |

As três variáveis que mudam entre A e B: **pool 10→20**, **hold síncrono removido**, **limiter removido**. Comparar A e B isola config, não causa.

## Evidência de gargalo (coleta simultânea ao k6)

| | A — demo | B — pod real |
| :--- | :--- | :--- |
| `v1-api` CPU (limite 1 vCPU) | ~9% | — |
| `v1-api-real` CPU (limite 1 vCPU) | — | **103–104%** (saturado) |
| `v1-gateway` CPU (limite 0,5) | ~53% | 0% |
| `v1-postgres` CPU (limite 1) | 1,5–5% | 27–34% |
| `pg_stat_activity` waits | só `Client/ClientRead` (conexões ociosas do pool) — **zero `Lock`** | `Lock/tuple` **8–16**, `Lock/transactionid` 1–2, `IO/WALSync` 1 |
| loadavg do host (16 cores) | 15–22 durante a corrida | — |

Leitura honesta:
- **B**: o limite de **1 vCPU do container da API** está saturado (103%) e o Postgres não (27–34%). Há contention de hot row (`Lock/tuple` 8–16), mas ela é secundária — a afirmação anterior de que "o gargalo é a hot row, não o pool" era hipótese; a medição mostra CPU da API primeiro, lock depois.
- **A**: nem API (9%) nem Postgres (1,5–5%) saturam, e o pool está ocioso (só `ClientRead`). A latência de leitura (~70ms) vem da **contention do host** com 11k req/s de shed (loadavg 15–22 em 16 cores), não de fila de pool. O teto de 60 aceitos/s é o **limiter**, não o pool.
- `limit_req` está com **`nodelay`**: o burst de 20 passa na hora e o excedente é 429 — o nginx não enfileira, então não distorce a latência.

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