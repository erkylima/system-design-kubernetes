-- V1 Baseline Síncrona — schema PostgreSQL
-- Fluxo: Client -> API Gateway -> Monolithic Ledger (ACID) -> Notification HTTP

CREATE TABLE accounts (
    account_id UUID PRIMARY KEY,
    balance NUMERIC(18,2) NOT NULL DEFAULT 1000.00,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Hot row para testes de contention (k6 dispara tudo nesta conta)
INSERT INTO accounts (account_id, balance)
VALUES ('00000000-0000-0000-0000-000000000001', 1000000.00);

CREATE TABLE transactions (
    tx_id UUID PRIMARY KEY,
    account_id UUID NOT NULL REFERENCES accounts(account_id),
    amount NUMERIC(18,2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indice para consulta de saldo/extrato por conta
CREATE INDEX idx_transactions_account_id ON transactions(account_id);