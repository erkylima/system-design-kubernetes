# Capacidade & Throughput por Estágio (medido + projetado)

Alvo de escala: **200M tx/dia, pico 10.000 TPS, 50.000 RPS de leitura, 5 MB/s de ingestão**.
Orçamento local do lab V1: **4 vCPU / 8 GB** (compose com `deploy.resources.limits`).

\* **Usuários simultâneos** = requisições em voo processadas **sem shed** (sem 429/fila descartada). Em event-driven, o backlog do Kafka desacopla "usuários" de "processamento": a borda aceita todos (202) e o processamento escala atrás.

| Versão | Compute (Vertical) | Throughput (Vertical) | Usuários Simultâneos (Vertical)* | Compute (Horizontal se possível / Prod) | Throughput (Horizontal se possível) | Usuários Simultâneos (Horizontal se possível)* |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **V1** | 2 vCPU / 2 GB (api 1+1 GB, PG 1+1 GB; pool **10**) | **~65 TPS** (medido: 60 aceitos, p95 286ms) | ~60 em voo; teste 100 VUs shedou 99,4% | — (não testado) | — | — |
| **V2** | — (a medir na implementação) | — | — | — | — | — |
| **V3** | — (a medir na implementação) | — | — | — | — | — |
| **V4** | — (a medir na implementação) | — | — | — | — | — |

## Medições reais do lab (25/12/2026, k6 10→100 VUs, 50s)

- **454.885 requisições** disparadas (~9.093 req/s de tentativa).
- **~60 req/s aceitos** (201): edge limiter (60 r/s + burst 20) shedou ~99,4% com 429.
- **Latência dos aceitos (writes):** p95 = **286 ms**, p99 = **89 ms** (transação ACID + 100ms de notificação stub).
- **Leitura (profile 80% reads / 20% writes):** leitura aceita p95 = **88,6ms** — compete pelo mesmo pool de 10 e mesmo limiter; tentativa 13.133 req/s, shed na borda igual. Na V2/V3 a leitura sai do pool (cache/replica).
- **Teto do monolito:** pool 10 × ~150ms ≈ **65 TPS** — 150× abaixo do pico-alvo de 10k TPS.
- **Conclusão:** banda (5 MB/s) não é gargalo; são **pool de conexões + row lock na hot row + dependência síncrona**.

## Amostras comparadas (k6 10→100 VUs, 50s, 80% reads / 20% writes)

| Cenário | Config | Aceitas | Shed (429) | Write 201 p95 | Read p95 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **A — demo V1** | pool 10, hold síncrono 150ms, limiter 60 r/s | ~60 req/s | ~99% | ~286ms | ~90ms |
| **B — pod real** | pool 20, notificação async, sem limiter | **1.101 req/s** | 0% | **358ms** (med 74ms, max 2,08s) | rápido |

B mostra o **teto da hot row** (writes na mesma conta serializam → fila de lock), não o pool: para ver o teto de ~2k do pool seria preciso contas diversas. A mostra o teto do pool+hold síncrono com shed na borda.

## Proveniência dos números

- **V1:** medido no lab (k6, 25/12/2026).
- **V2/V3:** **projeções** — alvo 10k TPS vem dos requisitos (00-requirements-and-math); ~2k vertical é aritmética de design (1 worker síncrono ~1–2k msg/s); horizontal 10k é o teto arquitetural (128 partições, KEDA ≤ 128). Serão **substituídos por medições k6** ao implementar cada versão.
- **Horizontal V1 (~650):** assume `max_connections=100` default do PG; não testado.
- **V4:** n/a por design (control plane provisiona).

## O que quebra em 10× na V1

- 10× usuários (600 TPS alvo): pool precisaria de ~100 conexões → `max_connections` estoura; hot row serializa `UPDATE` → contention.
- Vertical: 8 cores/16 GB leva a ~500 TPS — ainda 20× abaixo do alvo.
- Horizontal: limitado pelo PG single-node e pela hot row → **motiva V2** (stateless na borda + Kafka no meio).