#!/usr/bin/env bash
# Which days ingest/gtfs.sh fetches when run with no arguments, against a
# ClickHouse seeded with SIRI and GTFS days, a curl that answers whether the
# archive has a day, and an archive that answers every read with 404, so nothing
# is downloaded.
#
#   CH_CLIENT="clickhouse client" tests/gtfs-days.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=gtfs_days_test
BIN=$(mktemp -d); trap 'kill $archive; rm -rf "$BIN"; $CH --query "DROP DATABASE IF EXISTS $DB" </dev/null' EXIT

mkdir "$BIN/archive"
PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$BIN/archive" > /dev/null 2>&1 & archive=$!

day() { date -u -d "$1" +%Y/%m/%d; }
NOT_ARCHIVED=$(day '1 day ago')

# HEAD (-I) answers whether the archive has a day: every day but NOT_ARCHIVED.
cat > "$BIN/curl" <<STUB
#!/bin/sh
url=""; head=0
for a; do case "\$a" in --head|-[!-]*I*) head=1 ;; http*://*) url=\$a ;; esac; done
day=\$(echo "\$url" | sed -E 's#.*/gtfs_archive/([0-9/]+)/.*#\1#')
[ \$head = 1 ] || exit 2
echo "\$day" >> "$BIN/heads"
[ "\$day" = "$NOT_ARCHIVED" ] && exit 22
exit 0
STUB
chmod +x "$BIN/curl"

# Seeds SIRI on the given days, GTFS days recorded as loaded, and routes with no
# such record (a load cut off before it finished), runs the script, and
# sets $gets (days it tried to read, in order) and $rc. Nothing may be left
# in TMPDIR, whatever failed.
run() {
  local siri=$1 gtfs=$2 partial=${3:-} d values=""
  rm -rf "$BIN/heads" "$BIN/tmp"; touch "$BIN/heads"; mkdir "$BIN/tmp"
  IFS=, read -ra siri_days <<<"$siri"
  for d in "${siri_days[@]}"; do values+="('$(day "$d")/08/00'),"; done
  local gtfs_values=""
  IFS=, read -ra gtfs_days <<<"$gtfs"
  local loaded_values="" partial_values=""
  for d in "${gtfs_days[@]}"; do gtfs_values+="(1, '$(date -u -d "$d" +%F)'),"; loaded_values+="('gtfs', '$(date -u -d "$d" +%F)'),"; done
  IFS=, read -ra partial_days <<<"$partial"
  for d in "${partial_days[@]}"; do partial_values+="(1, '$(date -u -d "$d" +%F)'),"; done
  $CH --multiquery --query "
    DROP DATABASE IF EXISTS $DB;
    CREATE DATABASE $DB;
    CREATE TABLE $DB.siri_snapshot_seen (siri_snapshot_id String) ENGINE = ReplacingMergeTree ORDER BY siri_snapshot_id;
    CREATE TABLE $DB.gtfs_route (id Int32, date Nullable(Date32)) ENGINE = MergeTree ORDER BY id;
    CREATE TABLE $DB.backfill_progress (step LowCardinality(String), day Date) ENGINE = MergeTree ORDER BY (step, day);
    ${values:+INSERT INTO $DB.siri_snapshot_seen VALUES ${values%,};}
    ${gtfs_values:+INSERT INTO $DB.gtfs_route VALUES ${gtfs_values%,};}
    ${loaded_values:+INSERT INTO $DB.backfill_progress VALUES ${loaded_values%,};}
    ${partial_values:+INSERT INTO $DB.gtfs_route VALUES ${partial_values%,};}" </dev/null
  rc=0
  PATH="$BIN:$PATH" TMPDIR="$BIN/tmp" GTFS_ARCHIVE=http://127.0.0.1:$PORT/gtfs_archive \
    CH_DB=$DB CH_CLIENT="$CH" ./ingest/gtfs.sh > "$BIN/out" 2>&1 || rc=$?
  gets=$(sed -nE 's#^== (reading|downloading) ([0-9]{4})-([0-9]{2})-([0-9]{2})$#\2/\3/\4#p' "$BIN/out" | tr '\n' ' ')
  left=$(find "$BIN/tmp" -mindepth 1 | head -3)
  [ -z "$left" ] || { echo "FAIL: a failed load left $left behind" >&2; exit 1; }
}

# A hole behind the newest GTFS day is the case that matters: the first load
# brought SIRI up to date and GTFS only for its last day. The day the archive
# lacks is skipped, the newest real hole is fetched, its failure stops the run
# before anything older, and nothing is staged from a failed download.
run "10 days ago, 2 days ago, 1 day ago, today" "2 days ago, today"
want="$(day '10 days ago') "
[ "$gets" = "$want" ] || { cat "$BIN/out"; echo "FAIL: downloaded '$gets', want '$want'" >&2; exit 1; }
grep -qx "$NOT_ARCHIVED" "$BIN/heads" || { echo "FAIL: never asked the archive about $NOT_ARCHIVED" >&2; exit 1; }
[ "$rc" != 0 ] || { echo "FAIL: the download failed and the script still exited 0" >&2; exit 1; }
others=$($CH --query "SELECT count() FROM system.tables WHERE database = '$DB' AND name NOT IN ('gtfs_route', 'siri_snapshot_seen', 'backfill_progress')" </dev/null)
[ "$others" = 0 ] || { echo "FAIL: a failed download went on to stage and load ($others tables created)" >&2; exit 1; }

# Newest first: the days people look at are the recent ones, and a long hole
# takes several runs to fill.
run "10 days ago, 5 days ago, today" "today"
want="$(day '5 days ago') "
[ "$gets" = "$want" ] || { echo "FAIL: with a hole of two days, fetched '$gets' first, want the newer '$want'" >&2; exit 1; }

# Today is loaded even before any SIRI for it has landed.
run "" ""
want="$(day today) "
[ "$gets" = "$want" ] || { echo "FAIL: with nothing loaded, downloaded '$gets', want today '$want'" >&2; exit 1; }

# A day whose load was cut off after some routes went in is fetched again.
run "5 days ago, today" "today" "5 days ago"
want="$(day '5 days ago') "
[ "$gets" = "$want" ] || { echo "FAIL: a day with routes and no record of a finished load: fetched '$gets', want '$want'" >&2; exit 1; }

# Every SIRI day has its GTFS: nothing to ask, nothing to fetch.
run "5 days ago, today" "5 days ago, today"
if [ -n "$gets" ] || [ -s "$BIN/heads" ] || [ "$rc" != 0 ]; then
  echo "FAIL: up to date, yet asked '$(tr '\n' ' ' < "$BIN/heads")', fetched '$gets', exited $rc" >&2; exit 1
fi
echo ok
