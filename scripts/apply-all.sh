#!/usr/bin/env bash
# Brings a database to this commit: tables, migrations and views, then the
# ingest chain if the database holds its history. deploy/aws/bin/deploy.sh runs
# it on every deploy; in Hasadna's cluster it is the jobs pod's init container
# (deploy/hasadna/).
#
# The ingest chain is installed only once the first load has installed it.
# Before that the database is empty or still loading, and the chain would mint
# ids alongside the load: scripts/first-load.sh installs it itself after the
# history is in. The projections wait until the load has published its copy,
# which is smaller without them, and filling them under a load rewrites every
# part twice.
set -euo pipefail
cd "$(dirname "$0")/.."
export CH_DB=${CH_DB:-stride}
export CH_CLIENT=${CH_CLIENT:-clickhouse client}

./scripts/wait-for-clickhouse.sh

# A busy server can have its memory full, and then every query fails until
# ClickHouse stops the largest one; so the ones below that look and stop are
# tried again for up to a minute.
retry() {
  local i
  for i in 1 2 3 4 5 6; do
    "$@" && return 0
    [ "$i" = 6 ] || sleep 10
  done
  return 1
}

done_stage() {
  retry $CH_CLIENT --query "SELECT argMax(status, at) = 'done' FROM \`$CH_DB\`.first_load WHERE stage = '$1'"
}

# The first load's own record, where there is one. A restore brings the
# enrichment's views with it, so while it runs they are registered and say
# nothing about whether the load is done. A database with no record was loaded
# some other way (./up.sh), and its views are all there is to go by.
if [ "$(retry $CH_CLIENT --query "EXISTS TABLE \`$CH_DB\`.first_load")" = 1 ]; then
  chain=$(done_stage live)
  projections=$([ "$(done_stage publish)" = 1 ] || [ "$(done_stage projections)" = 1 ] && echo 1 || echo 0)
else
  chain=$(retry $CH_CLIENT --query "
    SELECT count() > 0 FROM system.view_refreshes
    WHERE database = '$CH_DB' AND startsWith(view, 'enrich_')")
  projections=$chain
fi

if [ "$chain" = 0 ]; then
  PROJECTIONS=0 ./scripts/apply-schema.sh
  echo "the enrichment chain is not installed yet; scripts/first-load.sh owns that"
  exit 0
fi

# The refreshes are stopped while the files apply. On a 1.5 GiB server, a
# refresh digesting a backlog can take all of it, and DDL issued meanwhile fails
# with MEMORY_LIMIT_EXCEEDED (a deploy on 2026-12-27, with four enrichment
# inserts running after a four-day catch-up). SYSTEM STOP VIEW also cancels
# a refresh in flight (measured on ClickHouse 26.10.2 and 27.1), so the memory
# is free at once. CREATE OR REPLACE starts a view again, so the stop is
# repeated after every file. Only the views stopped here are started at the
# end, so a view somebody stopped on purpose stays stopped.
paused=""
pause() {
  local views v
  views=$(retry $CH_CLIENT --query "
    SELECT view FROM system.view_refreshes
    WHERE database = '$CH_DB' AND status != 'Disabled' FORMAT TSV")
  for v in $views; do
    retry $CH_CLIENT --query "SYSTEM STOP VIEW \`$CH_DB\`.\`$v\`"
    paused="$paused $v"
  done
  # A cancelled refresh takes a moment to stop.
  local i
  for i in $(seq 60); do
    [ "$(retry $CH_CLIENT --query "
      SELECT count() FROM system.view_refreshes
      WHERE database = '$CH_DB' AND status = 'Running'")" = 0 ] && return 0
    sleep 1
  done
  echo "a cancelled refresh is still running after a minute" >&2
  return 1
}
resume() {
  local v
  for v in $(tr ' ' '\n' <<< "$paused" | sort -u); do
    retry $CH_CLIENT --query "SYSTEM START VIEW \`$CH_DB\`.\`$v\`" ||
      echo "WARNING: could not start $v again" >&2
  done
}
trap resume EXIT

pause
if [ "$projections" = 1 ]; then
  ./scripts/apply-schema.sh
else
  PROJECTIONS=0 ./scripts/apply-schema.sh
  echo "the projections wait for the first load to publish its copy"
fi
pause
for f in siri enrich gtfs-link duration-history health; do
  $CH_CLIENT --database "$CH_DB" --multiquery < "ingest/$f.sql"
  pause
done
