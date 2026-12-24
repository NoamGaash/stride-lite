# One image for everything that talks to ClickHouse from outside it: the API,
# the schema and migrations, and the ingest and archive jobs. Which one runs is
# the command; where ClickHouse is comes from the environment (deploy/hasadna/).
FROM clickhouse/clickhouse-server:26.10 AS clickhouse

FROM node:26-bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl python3 awscli zstd systemd \
 && rm -rf /var/lib/apt/lists/*
# The client only; the server runs elsewhere. Same release as the server.
COPY --from=clickhouse /usr/bin/clickhouse /usr/local/bin/clickhouse
# systemd for journalctl alone: on a host that mounts its journal in, /ops/logs
# reads the units' logs (deploy/aws/node/systemd/stride-api.service).

WORKDIR /app
COPY api/package.json api/package-lock.json api/
# tsx is the one runtime dependency besides the client: the source runs as it
# is, and the compiler, the types and the test runner stay out of the image.
RUN cd api && npm ci --omit=dev && npm cache clean --force
COPY api api
COPY db db
COPY ingest ingest
COPY scripts scripts

ENV NODE_ENV=production CH_DB=stride PORT=8080
USER node
WORKDIR /app/api
EXPOSE 8080
CMD ["npx", "tsx", "src/server.ts"]
