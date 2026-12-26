FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# Contexto de build = apps/v3/ (ledger-core compartilhado com o retry-worker).
COPY ledger_core.py .
COPY idempotent-worker/worker.py .
CMD ["python", "worker.py"]