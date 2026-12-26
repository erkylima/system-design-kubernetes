import os

from ledger_core import TOPIC_RETRY_5S, TOPIC_RETRY_30S, run

TOPIC_MAIN = os.environ.get("KAFKA_TOPIC", "transaction-events")

if __name__ == "__main__":
    # Grupo isolado da V2 (ledger-processors): a V3 reprocessa do zero com
    # offsetResetPolicy=earliest no ScaledObject.
    run([TOPIC_MAIN], os.environ.get("KAFKA_GROUP", "v3-ledger-processors"))