import json
import os
import uuid

from confluent_kafka import Producer
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "platform-kafka-kafka-bootstrap:9092")
TOPIC = os.environ.get("KAFKA_TOPIC", "transaction-events")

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

app = FastAPI(title="V2 Ingress API")


class TransactionIn(BaseModel):
    account_id: str
    amount: float


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.post("/transactions", status_code=202)
def create_transaction(tx: TransactionIn):
    tx_id = uuid.uuid4().hex
    payload = json.dumps(
        {"tx_id": tx_id, "account_id": tx.account_id, "amount": tx.amount}
    )
    try:
        # key = account_id: a mesma conta sempre cai na mesma partição, mantendo a ordem por conta.
        producer.produce(TOPIC, key=tx.account_id.encode(), value=payload)
        # acks=all + min.insync.replicas=2: 202 só depois do flush confirmado pelo broker.
        producer.flush(10)
    except BufferError:
        raise HTTPException(status_code=503, detail="local queue full")
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))
    return {"tx_id": tx_id, "status": "accepted"}