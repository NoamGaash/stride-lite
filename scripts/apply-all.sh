#!/usr/bin/env bash
# Brings a database to this commit: tables, migrations and views, then the
# ingest chain if the database holds its history. deploy/aws/bin/deploy.sh runs
# it on every deploy; in Hasadna's cluster it is the jobs pod's init container
# (deploy/hasadna/).
#
# The ingest chain is installed only once the first load has installed it,
# which the enrichment's views being registered says. Before that the database
# is empty or still loading, and the chain would mint ids alongside the load:
# scripts/first-load.sh installs it itself after the history is in. For the
# same reason the projections wait until then: filling them under a load
# rewrites every part twice.
set -euo pipefail
cd "$(dirname "$0")/.."
export CH_DB=${CH_DB:-stride}
export CH_CLIENT=${CH_CLIENT:-clickhouse client}

./scripts/wait-for-clickhouse.sh

# The first load's own record, where there is one. A restore brings the
# enrichment's views with it, so while it runs they are registered and say
# nothing about whether the load is done.
if [ "$($CH_CLIENT --query "EXISTS TABLE \`$CH_DB\`.first_load")" = 1 ]; then
  loaded=$($CH_CLIENT --query "
    SELECT argMax(status, at) = 'done' FROM \`$CH_DB\`.first_load WHERE stage = 'live'")
else
  loaded=$($CH_CLIENT --query "
    SELECT count() FROM system.view_refreshes
    WHERE database = '$CH_DB' AND startsWith(view, 'enrich_')")
fi

if [ "$loaded" = 0 ]; then
  PROJECTIONS=0 ./scripts/apply-schema.sh
  echo "the enrichment chain is not installed yet; scripts/first-load.sh owns that"
  exit 0
fi

./scripts/apply-schema.sh
for f in siri enrich gtfs-link duration-history health; do
  $CH_CLIENT --database "$CH_DB" --multiquery < "ingest/$f.sql"
done
