# TapIn FastAPI API (+ same image for the release-poll cron service)
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# Avatars persist on a Railway Volume mounted at /data/uploads (see docs).
RUN mkdir -p /data/uploads/avatars /app/uploads/avatars

EXPOSE 8000

# Railway injects PORT. Shell form so ${PORT} expands.
CMD ["sh", "-c", "uvicorn main:app --host 0.0.0.0 --port ${PORT:-8000}"]
