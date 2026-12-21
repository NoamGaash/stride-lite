#!/usr/bin/env bash
# scripts/first-load.sh restoring a real backup from a local S3 (moto) into a
# database the schema was already applied to, with the ingest scripts stubbed:
# it resumes after a failure and after a restore cut off half way, keeps its record out of the backup, and never
# takes a query it could not run for a stage that did not.
#
#   S3=http://127.0.0.1:5000 CH_CLIENT="clickhouse client" tests/first-load.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
case $CH in ./*) CH=$PWD/${CH#./} ;; esac
S3=${S3:?a moto server, e.g. http://127.0.0.1:5000}
SRC=first_load_src DB=first_load_dst
URL="$S3/stride-first-load-test/run-$(date +%s)"
export AWS_ACCESS_KEY_ID=AKIAFIRSTLOADTEST001 AWS_SECRET_ACCESS_KEY=first-load-test
W=$(mktemp -d)
q() { $CH --query "$1" < /dev/null; }
trap 'rm -rf "$W"; q "DROP DATABASE IF EXISTS $SRC"; q "DROP DATABASE IF EXISTS $DB"' EXIT
fail() { echo "FAIL: $*" >&2; [ ! -f "$W/out" ] || tail -15 "$W/out" >&2; exit 1; }

# The repository's scripts and schema; an ingest that does nothing, and a GTFS
# load that fails while $W/gtfs.down exists.
cp -r scripts db "$W/"; mkdir "$W/ingest" "$W/bin"
for f in siri enrich gtfs-link duration-history health; do echo 'SELECT 1 FORMAT Null;' > "$W/ingest/$f.sql"; done
printf '#!/bin/sh\n[ ! -e "%s/gtfs.down" ]\n' "$W" > "$W/ingest/gtfs.sh"
printf '#!/bin/sh\n' > "$W/ingest/backfill-range.sh"
# "Is there a backup?" is asked with the aws CLI, which knows only s3:// URLs.
printf '#!/bin/sh\necho 1\n' > "$W/bin/aws"
# A client that fails the second time it is asked for a stage's state.
cat > "$W/bin/flaky" <<STUB
#!/bin/sh
case "\$*" in *"FROM first_load WHERE"*) echo x >> "$W/asked"; [ "\$(wc -l < "$W/asked")" != 2 ] || exit 210 ;; esac
exec $CH "\$@"
STUB
chmod +x "$W"/ingest/*.sh "$W"/bin/*

load() {
  PATH="$W/bin:$PATH" CH_DB=$DB BACKUP_DB=$SRC CH_CLIENT="${1:-$CH}" FIRST_LOAD_LOCK="$W/lock" \
    BACKUP_URL="$URL/src/" BACKUP_PUBLISH="$URL/dst/" "$W/scripts/first-load.sh" > "$W/out" 2>&1
}
rows() { q "SELECT count() FROM $DB.siri_vehicle_location"; }

curl -sf -X PUT "$S3/stride-first-load-test" > /dev/null || true
for db in $SRC $DB; do
  q "DROP DATABASE IF EXISTS $db"
  CH_DB=$db CH_CLIENT="$CH" PROJECTIONS=0 scripts/apply-schema.sh > /dev/null
  q "INSERT INTO $db.node_metrics VALUES (now(), 1, 1, 1)"
done
q "INSERT INTO $SRC.siri_vehicle_location (id, siri_snapshot_id, recorded_at_time) SELECT 1, 1, now()"
q "INSERT INTO $SRC.siri_snapshot_seen VALUES ('2026/11/07/08/00')"
# Incompressible, so that a restore held to 1 MB/s is still running when killed.
q "INSERT INTO $SRC.siri_stop (id, code) SELECT number, number FROM numbers(10)"
q "CREATE TABLE $SRC.bulk (s String) ENGINE = MergeTree ORDER BY tuple()"
q "INSERT INTO $SRC.bulk SELECT randomString(1000) FROM numbers(15000)"
# A database that finished its own first load, one migration behind this commit.
$CH --database $SRC --multiquery < db/first-load.sql
q "INSERT INTO $SRC.first_load (stage, status) VALUES ('publish', 'done')"
last=$(basename "$(ls db/migrations/*.sql | tail -1)")
q "DELETE FROM $SRC.schema_migrations WHERE name = '$last'"
CH_DB=$SRC CH_CLIENT="$CH" scripts/backup.sh save "$URL/src/" > /dev/null

# The client is killed and the server goes on restoring, as when a pod is
# replaced. What it had restored by then is in siri_stop and not yet in
# siri_vehicle_location.
restores() { q "SELECT count() FROM system.processes WHERE query LIKE 'RESTORE DATABASE%$DB%'"; }
export -f load; export W DB SRC CH URL
setsid bash -c 'load "$CH --max_backup_bandwidth 1000000"' & pid=$!
for _ in $(seq 100); do [ "$(restores)" = 0 ] || break; sleep 0.1; done
sleep 1; kill -9 -- -"$pid"; wait "$pid" 2> /dev/null || true
[ "$(restores)" = 1 ] || fail "the restore did not outlive its client, so this proves nothing"
q "INSERT INTO $DB.siri_stop (id, code) VALUES (99, 99)"

touch "$W/gtfs.down"
load && fail "the GTFS stage failed and the load exited 0"
[ "$(restores)" = 0 ] || fail "the restore that was cut off is still running beside the new one"
[ "$(rows)" = 1 ] || fail "restored $(rows) rows, want 1"
got=$(q "SELECT (SELECT count() FROM $DB.siri_stop), (SELECT count() FROM $DB.bulk) FORMAT CSV")
[ "$got" = 10,15000 ] || fail "after a restore cut off half way, siri_stop and bulk hold $got rows, want 10,15000"
got=$(q "SELECT stage, status FROM $DB.first_load ORDER BY at FORMAT CSV" | tr -d '"' | tr '\n' ' ')
[ "$got" = "history,started history,started source,restore history,done gtfs,started " ] || fail "recorded: $got"
[ "$(q "SELECT count() FROM $DB.schema_migrations WHERE name = '$last'")" = 1 ] || fail "$last did not run over the restored data"

rm "$W/gtfs.down"
load "$W/bin/flaky" && fail "a failed state query did not stop the load"
[ "$(rows)" = 1 ] || fail "a failed state query emptied the database"
[ "$(q "SELECT count() FROM $DB.first_load WHERE stage = 'history'")" = 3 ] || fail "a failed state query re-ran the history stage"

load || fail "the load did not resume"
grep -qx 'history: already done' "$W/out" || fail "the history stage ran again"
load || fail "a finished load failed"
[ "$(grep -c 'already done' "$W/out")" = 5 ] || fail "a finished load ran a stage again"
echo "first-load: ok"
