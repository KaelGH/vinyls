FROM python:3.13-slim AS tools
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev libexpat1-dev libsqlite3-dev zlib1g-dev
COPY build_catalog.c build_tracks.c ./
RUN gcc -O2 -o /build_catalog build_catalog.c -lexpat -lsqlite3 && gcc -O2 -o /build_tracks build_tracks.c -lexpat -lsqlite3 -lz

FROM python:3.13-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
RUN apt-get update && apt-get install -y --no-install-recommends libexpat1 libsqlite3-0 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY --from=tools /build_catalog /build_tracks ./
COPY attest.py catalog.py server.py update.py finish_catalog.sql ./
USER 10001:10001
EXPOSE 8000
# No access log: what people search isn't written anywhere.
CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2", "--limit-concurrency", "200", "--no-access-log", "--no-server-header"]
