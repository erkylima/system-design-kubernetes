import os
import time
import uuid

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
from psycopg_pool import ConnectionPool

DSN = os.environ.get(
    "DATABASE_URL", "postgresql://ledger:ledger@postgres:5432/ledger"
)
# Demo: pool 10 + hold 100ms => teto ~93 TPS de escrita pura. Pod real: POOL_SIZE=20 + SYNC_NOTIFY=false.
POOL_SIZE = int(os.environ.get("POOL_SIZE", "10"))
SYNC_NOTIFY = os.environ.get("SYNC_NOTIFY", "true").lower() == "true"
pool = ConnectionPool(DSN, min_size=2, max_size=POOL_SIZE)

app = FastAPI(title="V1 Monolithic Ledger")


class TransactionIn(BaseModel):
    account_id: str
    amount: float


@app.post("/transactions", status_code=201)
def create_transaction(tx: TransactionIn):
    tx_id = str(uuid.uuid4())
    with pool.connection() as conn:
        with conn.transaction():
            row = conn.execute(
                "SELECT balance FROM accounts WHERE account_id = %s FOR UPDATE",
                (tx.account_id,),
            ).fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail="account not found")
            conn.execute(
                "UPDATE accounts SET balance = balance + %s, updated_at = NOW() "
                "WHERE account_id = %s",
                (tx.amount, tx.account_id),
            )
            conn.execute(
                "INSERT INTO transactions (tx_id, account_id, amount) "
                "VALUES (%s, %s, %s)",
                (tx_id, tx.account_id, tx.amount),
            )
        # Depois do COMMIT: mede retencao de conexao do pool, nao do row lock.
        if SYNC_NOTIFY:
            time.sleep(0.1)
    # No modo "pod real", a notificacao e async (fora do path do request).
    return {"tx_id": tx_id, "status": "COMMITTED"}


@app.get("/accounts/{account_id}")
def get_balance(account_id: str):
    with pool.connection() as conn:
        row = conn.execute(
            "SELECT balance FROM accounts WHERE account_id = %s",
            (account_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="account not found")
    return {"account_id": account_id, "balance": str(row[0])}


@app.get("/health")
def health():
    return {"status": "ok"}