#!/usr/bin/env bash
# The enrichment with a long history behind it: 500,000 snapshots already
# typed, and an hour pending in the landing table. A pass has to fit in a
# memory ceiling set by the hour, not by the history, and the six steps have
# to run one after another, never side by side.
#
#   CH_CLIENT="clickhouse client" tests/enrich-memory.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=memory_$$
q() { $CH --database "$DB" --query "$1" < /dev/null; }
trap '$CH --query "DROP DATABASE IF EXISTS $DB SYNC" < /dev/null' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# The refreshable chain, as DEPENDS ON draws it: each step after exactly the
# one before, starting from the route.
chain=$(grep -v '^--' ingest/enrich.sql | awk 'BEGIN { RS = ";\n" } /MATERIALIZED VIEW enrich_(route|stop|snapshot|ride|ride_stop|vehicle_location)\n/ {
  match($0, /VIEW [a-z_]+/); v = substr($0, RSTART + 5, RLENGTH - 5)
  d = "-"; if (match($0, /DEPENDS ON [a-z_, ]+\n/)) d = substr($0, RSTART + 11, RLENGTH - 12)
  printf "%s<%s ", v, d }')
want="enrich_route<- enrich_stop<enrich_route enrich_snapshot<enrich_stop enrich_ride<enrich_snapshot enrich_ride_stop<enrich_ride enrich_vehicle_location<enrich_ride_stop "
[ "$chain" = "$want" ] || fail "the steps do not form one line: $chain"

CH_DB=$DB CH_CLIENT="$CH" PROJECTIONS=0 ./scripts/apply-schema.sh > /dev/null
awk 'BEGIN { RS = ";\n" } !/REFRESH/ { print $0 ";" }' ingest/siri.sql ingest/enrich.sql ingest/health.sql \
  | $CH --database "$DB" --multiquery

# The history: a snapshot a minute from 2026-01-01, every one typed. The last
# of them stays in the landing table, as the current month does.
q "INSERT INTO siri_snapshot (id, snapshot_id, etl_status)
   SELECT toInt32(number + 1), formatDateTime(toDateTime('2026-01-01 00:00:00') + toIntervalMinute(number), '%Y/%m/%d/%H/%i'), 'loaded'
   FROM numbers(500000)"
q "INSERT INTO siri_snapshot_enriched SELECT toInt32(number + 1) FROM numbers(500000)"
q "INSERT INTO siri_snapshot_seen SELECT snapshot_id FROM siri_snapshot"
last=$(q "SELECT max(snapshot_id) FROM siri_snapshot")

# The hour pending: a hundred buses a minute after the history ends.
q "INSERT INTO siri_vehicle_location_raw
   SELECT formatDateTime(t, '%Y/%m/%d/%H/%i'), t, toString(bus % 7 + 1), '2026-12-14', toString(bus), '5', t,
          '34.78', '32.08', '90', '20', toString(bus), toString(100 + bus % 30), toString(bus % 30 + 1), '0'
   FROM (SELECT parseDateTime('$last', '%Y/%m/%d/%H/%i') + toIntervalMinute(1 + intDiv(number, 100)) AS t,
                number % 100 AS bus
         FROM numbers(6000))"

# Under the fix a step of this pass peaks below 60 MB here; the history alone,
# read as a set of names, is several times that.
CH_DB=$DB CH_CLIENT="$CH --max_memory_usage 150000000 --max_threads 2" ingest/enrich-once.sh 2026-12-14 \
  || fail "a pass over one pending hour did not fit in 150 MB with 500,000 snapshots behind it"
got=$(q "SELECT count() FROM siri_vehicle_location")
[ "$got" = 6000 ] || fail "$got of 6000 readings became typed rows"
echo "ok: one line of steps, and an hour typed within 150 MB over 500,000 snapshots of history"
