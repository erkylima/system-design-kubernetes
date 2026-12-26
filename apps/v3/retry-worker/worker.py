import os

from ledger_core import TOPIC_RETRY_30S, TOPIC_RETRY_5S, run

if __name__ == "__main__":
    # Consome os dois tópicos de retry; respeita next_attempt_at sem estourar
    # max.poll.interval.ms (600s no core + sleep em fatias de 5s).
    run([TOPIC_RETRY_5S, TOPIC_RETRY_30S], os.environ.get("KAFKA_GROUP", "v3-retry-processors"), wait_for_retry=True)