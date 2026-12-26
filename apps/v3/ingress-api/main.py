"""V3 Ingress API: producer assíncrono com batching real (sem flush por request).

Assinatura das rotas: `def` (síncronas) — o FastAPI executa em threadpool, então
`fut.result(timeout)` bloqueia uma thread do pool, NÃO o event loop. uvicorn com
`--workers 1`: o Producer é um único objeto em processo; múltiplos workers exigiriam
um producer por processo + coordenação externa (fora do escopo do lab).
"""
import json
import os
import threading
import uuid
from concurrent.futures import Future, TimeoutError as FutTimeout

import psycopg
import redis
from confluent_kafka import Producer
from fastapi import FastAPI, HTTPException, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel

BOOTSTRAP = os.environ.get(
    "KAFKA_BOOTSTRAP", "platform-kafka-kafka-bootstrap.kafka.svc.cluster.local:9092"
)
TOPIC = os.environ.get("KAFKA_TOPIC", "transaction-events")
DSN = os.environ.get(
    "DATABASE_URL", "postgresql://ledger:lab-local-password@pgbouncer:5432/ledger"
)
REDIS_URL = os.environ.get("REDIS_URL", "redis://redis:6379/0")

producer = Producer(
    {
        "bootstrap.servers": BOOTSTRAP,
        "acks": "all",
        "enable.idempotence": True,
        "compression.type": "lz4",
        "linger.ms": 5,
        "max.in.flight.requests.per.connection": 5,
    }
)

def _poll():
    while True:
        producer.poll(0.05)


# Uma única thread em background drena callbacks: preserva linger.ms=5 e lz4,
# que o flush(10) por request da V2 destruíam.
threading.Thread(target=_poll, daemon=True).start()

ACCEPT_LATENCY = Histogram("accept_202_seconds", "latência do 202")
ACCEPTED = Counter("accepted_total", "transações aceitas")
PUBLISH_ERRORS = Counter("publish_error_total", "falhas de publicação")

app = FastAPI(title="V3 Ingress API")
redis_client = redis.Redis.from_url(REDIS_URL)
ACCOUNT_CACHE_TTL = 30


class TransactionIn(BaseModel):
    account_id: str
    amount: float
    # Opcional: reenvio determinístico de duplicatas ponta a ponta (teste 3.A).
    tx_id: str | None = None


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/ready")
def ready():
    try:
        redis_client.ping()
    except redis.RedisError:
        # Redis é consultivo: não bloqueia o readiness (o DB arbitra idempotência).
        pass
    return {"status": "ready"}


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.post("/transactions", status_code=202)
def create_transaction(tx: TransactionIn):
    tx_id = tx.tx_id or str(uuid.uuid4())
    payload = json.dumps({"tx_id": tx_id, "account_id": tx.account_id, "amount": tx.amount})
    fut = Future()

    def on_delivery(err, msg):
        if err is not None:
            fut.set_exception(HTTPException(status_code=503, detail=str(err)))
        else:
            fut.set_result(None)

    try:
        producer.produce(TOPIC, key=tx.account_id.encode(), value=payload, on_delivery=on_delivery)
    except BufferError:
        raise HTTPException(status_code=503, detail="local queue full")
    try:
        # acks=all + min.insync.replicas=2: o 202 só sai quando o broker confirma.
        fut.result(timeout=10)
    except FutTimeout:
        PUBLISH_ERRORS.inc()
        raise HTTPException(status_code=504, detail="broker ack timeout")
    except HTTPException:
        PUBLISH_ERRORS.inc()
        raise
    ACCEPTED.inc()
    return {"tx_id": tx_id, "status": "accepted"}


@app.get("/accounts/{account_id}")
def get_account(account_id: str):
    # Read-through com cache curto no Redis; degradação graciosa: se o Postgres
    # degradar e o Redis tiver valor em cache, servimos com stale=true (read-only).
    try:
        cached = redis_client.get(f"account:{account_id}")
        if cached is not None:
            return json.loads(cached)
    except redis.RedisError:
        pass
    try:
        with psycopg.connect(DSN) as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT id, balance FROM accounts WHERE id = %s", (account_id,))
                row = cur.fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="account not found")
        body = {"account_id": row[0], "balance": str(row[1]), "stale": False}
        try:
            redis_client.setex(f"account:{account_id}", ACCOUNT_CACHE_TTL, json.dumps(body))
        except redis.RedisError:
            pass
        return body
    except HTTPException:
        raise
    except psycopg.Error:
        try:
            cached = redis_client.get(f"account:{account_id}")
            if cached is not None:
                body = json.loads(cached)
                body["stale"] = True
                return body
        except redis.RedisError:
            pass
        raise HTTPException(status_code=503, detail="degraded: postgres indisponível")