"""Núcleo compartilhado dos workers V3: idempotência, retry/DLQ e circuit breaker."""
import json
import os
import signal
import sys
import time
import uuid
from datetime import datetime, timezone

import psycopg
import redis
from confluent_kafka import Consumer, Producer
from prometheus_client import Counter, Gauge, Histogram, start_http_server

BOOTSTRAP = os.environ.get(
    "KAFKA_BOOTSTRAP", "platform-kafka-kafka-bootstrap.kafka.svc.cluster.local:9092"
)
DSN = os.environ.get(
    "DATABASE_URL", "postgresql://ledger:lab-local-password@pgbouncer:5432/ledger"
)
REDIS_URL = os.environ.get("REDIS_URL", "redis://redis:6379/0")

TOPIC_RETRY_5S = "transaction-retry-5s"
TOPIC_RETRY_30S = "transaction-retry-30s"
TOPIC_DLQ = "transaction-dlq"
MAX_RETRIES_5S = 3
MAX_RETRIES_30S = 3
BATCH_SIZE = int(os.environ.get("BATCH_SIZE", "200"))
CB_THRESHOLD = int(os.environ.get("CB_FAILURE_THRESHOLD", "5"))
CB_OPEN_SECONDS = float(os.environ.get("CB_OPEN_SECONDS", "15"))

PROCESSING_LATENCY = Histogram("processing_latency_seconds", "tempo por mensagem")
IDEMPOTENCY_HITS = Counter("idempotency_hit_total", "hits de idempotência", ["source"])
RETRY_PUBLISHED = Counter("retry_published_total", "mensagens re-publicadas", ["topic"])
DLQ_PUBLISHED = Counter("dlq_published_total", "mensagens enviadas ao DLQ")
DB_ERRORS = Counter("db_errors_total", "erros de banco")
CIRCUIT_STATE = Gauge("circuit_breaker_state", "0=fechado, 1=aberto")
BATCH_SIZE_G = Gauge("batch_size", "lote configurado")


class PermanentError(Exception):
    """Poison pill: JSON/schema/UUID/valor inválido — nunca adianta em retry."""


class TransientError(Exception):
    """Timeout/conexão/fault-injection — adianta em retry não-bloqueante."""


def parse_payload(msg):
    try:
        p = json.loads(msg.value())
        tx_id = str(uuid.UUID(str(p["tx_id"])))  # malformado -> ValueError
        account_id = str(p["account_id"])
        amount = float(p["amount"])
        if amount <= 0:
            raise PermanentError("amount must be > 0")
        return tx_id, account_id, amount
    except (json.JSONDecodeError, KeyError, TypeError, ValueError) as exc:
        raise PermanentError(f"invalid payload: {exc}")


def decode_headers(msg):
    return {
        (k.decode() if isinstance(k, bytes) else k):
        (v.decode() if isinstance(v, bytes) else v)
        for k, v in (msg.headers() or [])
    }


class CircuitBreaker:
    def __init__(self, threshold=CB_THRESHOLD, open_seconds=CB_OPEN_SECONDS):
        self.threshold = threshold
        self.open_seconds = open_seconds
        self.failures = 0
        self.opened_at = None

    def record_db_failure(self):
        self.failures += 1
        if self.opened_at is None and self.failures >= self.threshold:
            self.opened_at = time.monotonic()
            CIRCUIT_STATE.set(1)

    def is_open(self):
        return self.opened_at is not None

    def maybe_close(self):
        if self.opened_at is not None and time.monotonic() - self.opened_at >= self.open_seconds:
            self.opened_at = None
            self.failures = 0
            CIRCUIT_STATE.set(0)


def process_message(msg, conn, r, breaker):
    """Fluxo de idempotência correto. Levanta Permanent/Transient para o roteamento."""
    headers = decode_headers(msg)
    if headers.get("x-simulate-transient-error") == "true":
        breaker.record_db_failure()
        DB_ERRORS.inc()
        raise TransientError("injected transient failure")

    tx_id, account_id, amount = parse_payload(msg)

    # 1. Fast-path Redis: SOMENTE "COMPLETED" pula o DB.
    try:
        if r.get(tx_id) == b"COMPLETED":
            IDEMPOTENCY_HITS.labels(source="redis").inc()
            return
    except redis.RedisError:
        pass  # Redis é consultivo; o DB arbitra.

    # 2. Trava consultiva SET NX. Se já está "PROCESSING" por outro worker,
    # NÃO damos skip (um worker morto antes do COMMIT perderia a transação):
    # deixamos o UNIQUE(tx_id) do Postgres arbitrar.
    try:
        r.set(tx_id, "PROCESSING", nx=True, ex=10)
    except redis.RedisError:
        pass

    # 3. Transação atômica via PgBouncer (synchronous_commit=on).
    try:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO idempotent_keys (tx_id, account_id, amount, status) "
                "VALUES (%s, %s, %s, 'COMPLETED') "
                "ON CONFLICT (tx_id) DO NOTHING RETURNING tx_id",
                (tx_id, account_id, amount),
            )
            if cur.fetchone() is not None:
                cur.execute(
                    "UPDATE accounts SET balance = balance + %s WHERE id = %s",
                    (amount, account_id),
                )
                cur.execute(
                    "INSERT INTO transactions (account_id, amount) VALUES (%s, %s)",
                    (account_id, amount),
                )
            else:
                IDEMPOTENCY_HITS.labels(source="db").inc()
        conn.commit()
    except (psycopg.OperationalError, psycopg.InterfaceError) as exc:
        conn.rollback()
        DB_ERRORS.inc()
        raise TransientError(str(exc))
    except psycopg.Error as exc:
        conn.rollback()
        raise PermanentError(str(exc))

    # 4. Pós-COMMIT: marca COMPLETED no Redis (best-effort) — o offset é commitado
    # pelo chamador, depois da entrega confirmada.
    try:
        r.set(tx_id, "COMPLETED", ex=86400)
    except redis.RedisError:
        print(f"warning: redis mark failed for {tx_id} (DB already guaranteed)", flush=True)


def route_failure(msg, producer, exc):
    headers = decode_headers(msg)
    retry_count = int(headers.get("retry_count", "0")) + 1
    base = {
        "error_reason": str(exc)[:200],
        "original_topic": msg.topic(),
        "retry_count": str(retry_count),
        "failed_at": datetime.now(timezone.utc).isoformat(),
    }
    # Fault-injection persiste nos retries (senão o retry "sana" na 1ª tentativa
    # e a cadeia 5s→30s→DLQ não é demonstrável).
    if headers.get("x-simulate-transient-error") == "true":
        base["x-simulate-transient-error"] = "true"
    if isinstance(exc, PermanentError):
        producer.produce(TOPIC_DLQ, key=msg.key(), value=msg.value(), headers=base)
        DLQ_PUBLISHED.inc()
        producer.flush(10)  # confirma entrega antes do commit de offset
        return
    if retry_count <= MAX_RETRIES_5S:
        target = TOPIC_RETRY_5S
    elif retry_count <= MAX_RETRIES_5S + MAX_RETRIES_30S:
        target = TOPIC_RETRY_30S
    else:
        producer.produce(TOPIC_DLQ, key=msg.key(), value=msg.value(), headers=base)
        DLQ_PUBLISHED.inc()
        producer.flush(10)
        return
    base["next_attempt_at"] = datetime.now(timezone.utc).isoformat()
    producer.produce(target, key=msg.key(), value=msg.value(), headers=base)
    RETRY_PUBLISHED.labels(topic=target).inc()
    producer.flush(10)


def run(topics, group, wait_for_retry=False):
    start_http_server(9001)
    BATCH_SIZE_G.set(BATCH_SIZE)
    consumer = Consumer(
        {
            "bootstrap.servers": BOOTSTRAP,
            "group.id": group,
            "enable.auto.commit": False,
            "partition.assignment.strategy": "cooperative-sticky",
            # > 60s: o sleep do retry-30s (≤30s) não estoura o poll interval.
            "max.poll.interval.ms": "600000",
        }
    )
    consumer.subscribe(topics)
    producer = Producer(
        {
            "bootstrap.servers": BOOTSTRAP,
            "acks": "all",
            "enable.idempotence": True,
            "compression.type": "lz4",
            "linger.ms": 5,
        }
    )
    conn = psycopg.connect(DSN, autocommit=False)
    r = redis.Redis.from_url(REDIS_URL)
    breaker = CircuitBreaker()

    running = True

    def _stop(signum, frame):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    while running:
        if breaker.is_open():
            breaker.maybe_close()
        if breaker.is_open():
            # Kafka é o WAL durável: pausamos o consumo. NUNCA gravar em disco
            # efêmero/local — o offset já está no broker.
            consumer.pause(list(consumer.assignment()))
            time.sleep(1.0)
            continue

        msgs = consumer.consume(num_messages=BATCH_SIZE, timeout=1.0)
        msgs = [m for m in msgs if m is not None]
        if not msgs:
            continue

        for msg in msgs:
            if wait_for_retry:
                deadline = decode_headers(msg).get("next_attempt_at")
                if deadline:
                    try:
                        until = datetime.fromisoformat(deadline)
                    except ValueError:
                        until = None
                    while running and until and datetime.now(timezone.utc) < until:
                        time.sleep(min(5.0, (until - datetime.now(timezone.utc)).total_seconds()))
            t0 = time.monotonic()
            try:
                process_message(msg, conn, r, breaker)
            except (PermanentError, TransientError) as exc:
                route_failure(msg, producer, exc)
            finally:
                PROCESSING_LATENCY.observe(time.monotonic() - t0)

        # Offset commit só após o processamento/roteamento do lote (at-least-once:
        # rebalance pode reprocessar e o UNIQUE(tx_id) absorve).
        last = {}
        for m in msgs:
            last[m.partition()] = m
        for m in last.values():
            consumer.commit(message=m, asynchronous=False)

    print("shutdown: batch finalizado, commitando offsets", flush=True)
    consumer.close()
    producer.flush(10)
    conn.close()
    print("shutdown: consumer.close() e producer.flush() concluídos", flush=True)
    sys.exit(0)