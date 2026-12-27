#!/usr/bin/env bash
# The enrichment over a landing table holding more than a refresh should take:
# 150 pending snapshots, as a catch-up leaves them. siri_feed offers the oldest
# sixty, a snapshot with no coordinates takes no place among them, and
# ingest/enrich-once.sh repeats the steps until every snapshot is typed rows,
# with ids that neither repeat nor skip.
#
#   CH_CLIENT="clickhouse client" tests/enrich-batch.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=batch_$$
q() { $CH --database "$DB" --query "$1" < /dev/null; }
trap '$CH --query "DROP DATABASE IF EXISTS $DB SYNC" < /dev/null' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

CH_DB=$DB CH_CLIENT="$CH" PROJECTIONS=0 ./scripts/apply-schema.sh > /dev/null
awk 'BEGIN { RS = ";\n" } !/REFRESH/ { print $0 ";" }' ingest/siri.sql ingest/enrich.sql ingest/health.sql \
  | $CH --database "$DB" --multiquery

# One bus, one reading a minute for 150 minutes, then a snapshot of readings
# without coordinates before them all.
q "INSERT INTO siri_vehicle_location_raw
   SELECT formatDateTime(t, '%Y/%m/%d/%H/%i'), t, '1', '2026-12-24', '7', '5', t,
          '34.78', '32.08', '90', '20', 'bus', '100', '1', '0'
   FROM (SELECT toDateTime('2026-12-24 06:00:00') + toIntervalMinute(number) AS t FROM numbers(150))"
q "INSERT INTO siri_vehicle_location_raw VALUES
   ('2026/12/24/05/59', '2026-12-24 05:59:00', '1', '2026-12-24', '7', '5', '2026-12-24 06:00:00',
    '', '', '90', '20', 'bus', '100', '1', '0')"

got=$(q "SELECT uniqExact(siri_snapshot_id) FROM siri_feed")
[ "$got" = 60 ] || fail "siri_feed offers $got pending snapshots, want the oldest 60"
first=$(q "SELECT min(siri_snapshot_id) FROM siri_feed")
[ "$first" = 2026/12/24/06/00 ] || fail "the batch starts at $first, want 2026/12/24/06/00"

CH_DB=$DB CH_CLIENT="$CH" ingest/enrich-once.sh 2026-12-24
read -r n ids span < <(q "SELECT count(), uniqExact(id), max(id) - min(id) FROM siri_vehicle_location FORMAT TSV")
[ "$n" = 150 ] || fail "$n of 150 readings became typed rows"
[ "$ids" = 150 ] && [ "$span" = 149 ] || fail "ids: $ids distinct over a span of $span, want 150 over 149"
left=$(q "SELECT pending_from FROM siri_feed_batch")
[ "$left" = 9999 ] || fail "still pending from $left"
echo "ok: 60 at a time, 150 readings typed with ids 1 apart"
