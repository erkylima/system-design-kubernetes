import json
import os
import signal
import sys

import psycopg
from confluent_kafka import Consumer

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "platform-kafka-kafka-bootstrap:9092")
TOPIC = os.environ.get("KAFKA_TOPIC", "transaction-events")
GROUP = os.environ.get("KAFKA_GROUP", "ledger-processors")
BATCH_SIZE = int(os.environ.get("BATCH_SIZE", "200"))

DSN = os.environ.get(
    "DATABASE_URL", "postgresql://ledger:lab-local-password@pgbouncer:5432/ledger"
)

conn = psycopg.connect(DSN, autocommit=False)
consumer = Consumer(
    {
        "bootstrap.servers": BOOTSTRAP,
        "group.id": GROUP,
        # librdkafka 2.6 aceita o CooperativeSticky como "cooperative-sticky".
        "partition.assignment.strategy": "cooperative-sticky",
        "enable.auto.commit": False,
        "max.poll.interval.ms": "60000",
    }
)
consumer.subscribe([TOPIC])

running = True


def _stop(signum, frame):
    global running
    running = False


signal.signal(signal.SIGTERM, _stop)
signal.signal(signal.SIGINT, _stop)


def process(batch):
    # Micro-batch: um COMMIT por lote em vez de um por mensagem.
    with conn.cursor() as cur:
        for msg in batch:
            payload = json.loads(msg.value())
            cur.execute(
                "UPDATE accounts SET balance = balance + %s WHERE id = %s",
                (payload["amount"], payload["account_id"]),
            )
            cur.execute(
                "INSERT INTO transactions (account_id, amount) VALUES (%s, %s)",
                (payload["account_id"], payload["amount"]),
            )
    conn.commit()


def main():
    while running:
        messages = consumer.consume(num_messages=BATCH_SIZE, timeout=1.0)
        messages = [m for m in messages if m is not None]
        if not messages:
            continue
        process(messages)
        # Offset só depois do COMMIT no banco: em caso de queda, o lote é reprocessado.
        last_by_partition = {}
        for msg in messages:
            last_by_partition[msg.partition()] = msg
        for msg in last_by_partition.values():
            consumer.commit(message=msg, asynchronous=False)

    consumer.close()
    conn.close()
    sys.exit(0)


if __name__ == "__main__":
    main()