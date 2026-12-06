# syntax=docker/dockerfile:1

# Astuce : épingle l'image de base par digest (même valeur dans les deux stages)
#   docker buildx imagetools inspect python:3.15-slim
# puis remplace par python:3.15-slim@sha256:<digest>

# ---------------------------------------------------------------------------
# Stage 1 : build des dépendances (uv n'existe que dans ce stage)
# ---------------------------------------------------------------------------
FROM python:3.15-slim AS builder

ENV UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_COMPILE_BYTECODE=0

WORKDIR /app

COPY --from=ghcr.io/astral-sh/uv:0.13.13 /uv /bin/uv

COPY pyproject.toml uv.lock ./

# Le cache uv reste dans un mount BuildKit : il n'est jamais écrit dans l'image
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev --no-install-project

# ---------------------------------------------------------------------------
# Stage 2 : image finale (runtime uniquement)
# ---------------------------------------------------------------------------
FROM python:3.15-slim AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app \
    PATH="/app/.venv/bin:$PATH" \
    FLASK_DEBUG=0

# Correctifs de sécurité Debian (openssl, zstd...), puis suppression de pip,
# setuptools et wheel : inutiles au runtime et source d'alertes (paquets vendorisés)
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* \
    && python -m pip uninstall --yes pip setuptools wheel

# Utilisateur système non root, sans home
RUN useradd --system --uid 1000 --no-create-home --shell /usr/sbin/nologin appuser

WORKDIR /app

# Code et venv appartiennent à root et sont en lecture seule pour appuser
COPY --from=builder /app/.venv /app/.venv
COPY naas/ ./naas/

USER appuser

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/healthz', timeout=4)"]

EXPOSE 5000

CMD ["gunicorn", "--bind", "0.0.0.0:5000", "naas.wsgi:app"]
