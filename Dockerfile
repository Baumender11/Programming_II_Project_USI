# Multi-stage build: Node 20 builds the Vite frontend, Python 3.11 serves
# both the API and the compiled static assets via FastAPI StaticFiles.
# A single Railway service — no separate frontend container needed.

# ---------------------------------------------------------------------------
# Stage 1 — Build the React/Vite frontend to static dist/
# ---------------------------------------------------------------------------
FROM node:20-alpine AS frontend-builder

WORKDIR /app/frontend

# Install deps first so the layer is cached when only source changes.
COPY frontend/package.json frontend/package-lock.json* ./
RUN npm ci

# Copy source and build.
COPY frontend/ ./
RUN npm run build

# ---------------------------------------------------------------------------
# Stage 2 — Python 3.11 backend + compiled frontend assets
# ---------------------------------------------------------------------------
FROM python:3.11-slim

# Avoid .pyc clutter and force unbuffered stdout for clean docker logs.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Install system deps needed for compiled wheels (numpy, scipy, psycopg).
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        libpq-dev \
    && rm -rf /var/lib/apt/lists/*

# Copy and install Python deps first so the layer is cached when only app code changes.
COPY requirements.txt .
RUN pip install -r requirements.txt

# Copy app source.
COPY backend ./backend
COPY scripts ./scripts
COPY pyproject.toml .

# Copy the compiled frontend from stage 1.
COPY --from=frontend-builder /app/frontend/dist ./frontend/dist

EXPOSE 8000

# Run init_db.py (idempotent: creates tables + seeds assets/strategies) then
# start uvicorn. Railway injects PORT; we default to 8000 for local docker runs.
CMD python scripts/init_db.py && \
    exec uvicorn backend.main:app --host 0.0.0.0 --port "${PORT:-8000}"
