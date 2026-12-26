-- Evolução aditiva da V2 (mantém synchronous_commit=on).
-- Esta PK/UNIQUE em tx_id é a fonte de verdade definitiva de exactly-once lógico:
-- mesmo se o Redis perder tudo, o Postgres bloqueia a duplicata via ON CONFLICT DO NOTHING.
CREATE TABLE IF NOT EXISTS idempotent_keys (
  tx_id UUID PRIMARY KEY,
  -- TEXT (não UUID): as contas da V2 são texto ('hot-account', 'acct-N').
  -- Manter TEXT evita uma migração destrutiva do ledger existente.
  account_id TEXT NOT NULL,
  amount NUMERIC(18,2) NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'COMPLETED',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- A tabela cresce indefinidamente se não houver retenção. Em produção:
-- particione por intervalo de created_at (ex.: pg_partman, partições semanais)
-- e apague/descarte partições antigas (TTL ~ 90 dias), ou migre chaves velhas
-- para armazenamento frio (S3) mantendo só um índice compacto no Postgres.
CREATE INDEX IF NOT EXISTS idempotent_keys_created_idx ON idempotent_keys (created_at);