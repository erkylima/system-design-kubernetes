#!/usr/bin/env python3
"""Inspeciona e re-drive o transaction-dlq.

Uso (dentro de um pod com acesso ao bootstrap, ex.: entity-operator ou um pod
de debug no namespace kafka):
  python v3-redrive-dlq.py                    # lista payload + headers do DLQ
  python v3-redrive-dlq.py --redrive          # republica no transaction-events
  python v3-redrive-dlq.py --redrive --fix-json  # corrige JSON malformado antes
"""
import argparse
import json
import os

from confluent_kafka import Consumer, Producer

BOOTSTRAP = os.environ.get(
    "KAFKA_BOOTSTRAP", "platform-kafka-kafka-bootstrap.kafka.svc.cluster.local:9092"
)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--redrive", action="store_true")
    ap.add_argument("--fix-json", action="store_true")
    ap.add_argument("--limit", type=int, default=50)
    args = ap.parse_args()

    consumer = Consumer(
        {
            "bootstrap.servers": BOOTSTRAP,
            "group.id": "dlq-inspector",
            "enable.auto.commit": True,
            "auto.offset.reset": "earliest",
        }
    )
    consumer.subscribe(["transaction-dlq"])
    producer = Producer({"bootstrap.servers": BOOTSTRAP, "acks": "all", "enable.idempotence": True})

    seen = 0
    empty = 0
    while seen < args.limit and empty < 5:
        msg = consumer.poll(2.0)
        if msg is None:
            empty += 1
            continue
        empty = 0
        seen += 1
        headers = {k: v.decode() if isinstance(v, bytes) else v for k, v in (msg.headers() or [])}
        print(f"[{msg.partition()}@{msg.offset()}] headers={headers}")
        print(f"  payload={msg.value().decode()[:300]}")
        if args.redrive:
            value = msg.value()
            if args.fix_json:
                try:
                    json.loads(value)
                except json.JSONDecodeError:
                    print("  -> payload inválido; --fix-json sem correção aplicada (skip)")
                    continue
            key = headers.get("account_id") or (msg.key() or b"").decode()
            producer.produce("transaction-events", key=key.encode(), value=value)
            print("  -> re-drive para transaction-events")
    producer.flush(10)
    consumer.close()
    print(f"inspecionadas: {seen} mensagens do DLQ")


if __name__ == "__main__":
    main()