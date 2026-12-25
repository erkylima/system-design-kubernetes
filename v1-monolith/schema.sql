-- V1 Baseline Síncrona — schema PostgreSQL
-- Fluxo: Client -> API Gateway -> Monolithic Ledger (ACID) -> Notification HTTP

CREATE TABLE accounts (
    account_id UUID PRIMARY KEY,
    balance NUMERIC(18,2) NOT NULL DEFAULT 0.00,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE transactions (
    tx_id UUID PRIMARY KEY,
    account_id UUID NOT NULL REFERENCES accounts(account_id),
    amount NUMERIC(18,2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indice para consulta de saldo/extrato por conta
CREATE INDEX idx_transactions_account_id ON transactions(account_id);