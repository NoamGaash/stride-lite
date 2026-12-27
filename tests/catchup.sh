#!/usr/bin/env bash
# ingest/catchup.sh on a node whose ingest failed for a day and a half while
# it stayed up, and then came back: the newest snapshot is the running hour,
# and the hours of the gap are empty. Catch-up reads each of them again, and
# reads nothing once there is no gap. The loaders are stubs that record what
# they were asked for.
#
#   CH_CLIENT="clickhouse client" tests/catchup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=catchup_$$
W=$(mktemp -d)
q() { $CH --database "$DB" --query "$1" < /dev/null; }
trap 'rm -rf "$W"; $CH --query "DROP DATABASE IF EXISTS $DB" < /dev/null' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

cp ingest/catchup.sh "$W/"
printf '#!/bin/sh\necho "range $*" >> "%s/asked"\n' "$W" > "$W/backfill-range.sh"
printf '#!/bin/sh\necho "hour $*" >> "%s/asked"\n' "$W" > "$W/backfill.sh"
chmod +x "$W"/*.sh

$CH --query "CREATE DATABASE $DB" < /dev/null
q "CREATE TABLE siri_snapshot_seen (siri_snapshot_id String) ENGINE = ReplacingMergeTree ORDER BY siri_snapshot_id"
# One snapshot in every hour of the last 16 days but those 30 to 40 hours ago.
q "INSERT INTO siri_snapshot_seen
   SELECT formatDateTime(toStartOfHour(now()) - toIntervalHour(number), '%Y/%m/%d/%H/00')
   FROM numbers(16 * 24) WHERE number NOT BETWEEN 30 AND 40"
want=$(q "SELECT formatDateTime(toStartOfHour(now()) - toIntervalHour(number), 'hour %Y %m %d %H')
          FROM numbers(30, 11) ORDER BY number DESC")

CH_DB=$DB CH_CLIENT="$CH" "$W/catchup.sh" > "$W/out"
got=$(grep '^hour' "$W/asked" || true)
[ "$got" = "$want" ] || fail "asked for $(grep -c '^hour' "$W/asked" || true) empty hours, want the 11 of the gap:
$got"

# The gap filled, a run asks for no hour at all.
q "INSERT INTO siri_snapshot_seen
   SELECT formatDateTime(toStartOfHour(now()) - toIntervalHour(number), '%Y/%m/%d/%H/00')
   FROM numbers(30, 11)"
rm "$W/asked"
CH_DB=$DB CH_CLIENT="$CH" "$W/catchup.sh" > "$W/out" || fail "a run with no gap failed: $(tail -3 "$W/out")"
! grep -q '^hour' "$W/asked" || fail "asked for hours with no gap: $(grep '^hour' "$W/asked")"
echo "PASS: catch-up reads the empty hours of a gap the newest snapshot has moved past"
