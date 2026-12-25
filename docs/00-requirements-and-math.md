# Requisitos e Matemática de Escala — High-Scale Transaction Ledger

## Requisitos Funcionais

1. **Ingestão de transações:** aceitar débitos/créditos de pagamento de forma assíncrona e confiável.
2. **Consulta de saldo:** leitura do saldo corrente da conta (consistência eventual na leitura é aceitável; o ledger permanece a fonte da verdade).
3. **Ordenação estrita FIFO por `account_id`:** transações da mesma conta são processadas em ordem — garantida por particionamento no Kafka com `account_id` como partition key.

## Requisitos Não-Funcionais

1. **Alta disponibilidade:** sem SPOF; ingestão continua mesmo com degradação parcial de dependências.
2. **Consistência eventual na leitura:** leitura pode ser servida por cache/replica; o balance update é atômico no banco.
3. **Idempotência (*at-least-once* → *exactly-once* lógico):** deduplicação por `tx_id` (Redis `SETNX` + `UNIQUE constraint` no DB) antes do commit manual do offset.

## Fora de Escopo

- AML/compliance.
- Autenticação externa (OAuth/SSO).
- UI de notificações.

## Matemática de Escala

| Grandeza | Valor |
| :--- | :--- |
| Usuários ativos | **50M** |
| Transações por usuário/dia | **4** → **200M tx/dia** |
| Pico (TPS) | **10.000 TPS** (leitura 5× = 50.000 RPS) |
| Payload médio | **500 bytes** |
| Volume diário | **100 GB/dia** bruto |
| Ingestão de pico | **5 MB/s** (200M × 500 B ÷ 86.400 s) |

## Conclusão

Com pico de **5 MB/s**, banda de rede **não é o gargalo**. Os gargalos reais são:

1. **Lock contention no DB** (contas quentes — row locks em `UPDATE balance`).
2. **Ordenação por conta** (FIFO estrito por `account_id` sob concorrência).
3. **Falhas de dependências** (notificação, banco, rede — retry/DLQ/circuit breaker).