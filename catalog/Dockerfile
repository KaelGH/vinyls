FROM python:3.13-slim@sha256:8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f AS tools
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev libexpat1-dev libsqlite3-dev zlib1g-dev
COPY build_catalog.c build_tracks.c ./
RUN gcc -O2 -o /build_catalog build_catalog.c -lexpat -lsqlite3 && gcc -O2 -o /build_tracks build_tracks.c -lexpat -lsqlite3 -lz

FROM python:3.13-slim@sha256:8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f AS packages
COPY --from=ghcr.io/astral-sh/uv:0.14.0@sha256:63f073253f2826c7776cfd6072c08003422c4ada0ed87c7edc734ad2358f2c7f /uv /bin/
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-cache --no-python-downloads --compile-bytecode

FROM python:3.13-slim@sha256:8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f
ENV PATH=/app/.venv/bin:$PATH PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 SQLITE_TMPDIR=/data
RUN apt-get update && apt-get install -y --no-install-recommends libexpat1 libsqlite3-0 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=packages /app/.venv .venv
COPY --from=tools /build_catalog /build_tracks ./
COPY attest.py catalog.py server.py update.py finish_catalog.sql ./
USER 10001:10001
EXPOSE 8000
# No access log: what people search isn't written anywhere.
CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2", "--limit-concurrency", "200", "--no-access-log", "--no-server-header"]
