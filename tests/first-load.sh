#!/usr/bin/env bash
# scripts/first-load.sh restoring a real backup from a local S3 (moto) into a
# database the schema was already applied to, with the ingest scripts stubbed:
# it resumes after a failure and after a restore cut off half way, waits for a
# restore however long it takes, backfills from where the history ends, keeps
# a deploy from installing the chain or the projections early, builds the
# projections even when the publish fails, takes only its own copy as published,
# keeps its record out of the backup, and never takes a query it could not run
# for a stage that did not.
#
#   S3=http://127.0.0.1:5000 CH_CLIENT="clickhouse client" tests/first-load.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
case $CH in ./*) CH=$PWD/${CH#./} ;; esac
S3=${S3:?a moto server, e.g. http://127.0.0.1:5000}
SRC=first_load_src_$$ DB=first_load_dst_$$
URL="$S3/stride-first-load-test/run-$(date +%s)-$$"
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
# The backfill records where it was asked to start, and fails while
# $W/backfill.down exists. siri.sql leaves a mark, so it shows when the chain
# was installed.
printf '#!/bin/sh\necho "$1" >> "%s/backfill-from"\n[ ! -e "%s/backfill.down" ]\n' "$W" "$W" > "$W/ingest/backfill-range.sh"
echo 'CREATE TABLE IF NOT EXISTS chain_installed (x Int8) ENGINE = Memory;' > "$W/ingest/siri.sql"
# "Is there a backup?" is asked with the aws CLI, which knows only s3:// URLs.
printf '#!/bin/sh\necho 1\n' > "$W/bin/aws"
# A client that fails the second time it is asked for a stage's state.
cat > "$W/bin/flaky" <<STUB
#!/bin/sh
case "\$*" in *"FROM first_load WHERE"*) echo x >> "$W/asked"; [ "\$(wc -l < "$W/asked")" != 2 ] || exit 210 ;; esac
exec $CH "\$@"
STUB
# A client whose own receive_timeout is 2 s, and whose BACKUP and RESTORE are
# held to 1 MB/s: the 300 s default against hours of real restore, scaled down.
cat > "$W/bin/short" <<STUB
#!/bin/bash
case "\$*" in *receive_timeout*) ;; *) set -- --receive_timeout 2 "\$@" ;; esac
exec $CH --max_backup_bandwidth 1000000 "\$@"
STUB
chmod +x "$W"/ingest/*.sh "$W"/bin/*

load() {
  PATH="$W/bin:$PATH" CH_DB=$DB BACKUP_DB=$SRC CH_CLIENT="${1:-$CH}" FIRST_LOAD_LOCK="$W/lock" \
    BACKUP_URL="$URL/src/" BACKUP_PUBLISH="${PUBLISH:-$URL/dst/}" "$W/scripts/first-load.sh" > "$W/out" 2>&1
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
q "DELETE FROM $SRC.schema_migrations WHERE name IN ('$last', '005_record_loaded_gtfs_days.sql')"
# Routes loaded before GTFS days were recorded as finished.
q "INSERT INTO $SRC.gtfs_route (id, date) VALUES (1, '2026-11-07')"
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
load "$W/bin/short" && fail "the GTFS stage failed and the load exited 0"
[ "$(restores)" = 0 ] || fail "the restore that was cut off is still running beside the new one"
grep -q 'Timeout exceeded' "$W/out" && fail "the client gave up on a restore that was still running"
[ "$(rows)" = 1 ] || fail "restored $(rows) rows, want 1"
got=$(q "SELECT (SELECT count() FROM $DB.siri_stop), (SELECT count() FROM $DB.bulk) FORMAT CSV")
[ "$got" = 10,15000 ] || fail "after a restore cut off half way, siri_stop and bulk hold $got rows, want 10,15000"
got=$(q "SELECT stage, status FROM $DB.first_load ORDER BY at FORMAT CSV" | tr -d '"' | tr '\n' ' ')
[ "$got" = "history,started history,started source,restore watermark,2026-11-07 history,done gtfs,started " ] || fail "recorded: $got"

# A deploy while the load is unfinished. The restore brought the enrichment's
# views, and that must not read as a finished load.
q "CREATE MATERIALIZED VIEW $DB.enrich_probe REFRESH EVERY 1 HOUR ENGINE = Memory AS SELECT 1 AS x"
(cd "$W" && CH_DB=$DB CH_CLIENT="$CH" ./scripts/apply-all.sh > "$W/apply-all.out" 2>&1) || fail "apply-all failed: $(tail -3 "$W/apply-all.out")"
q "DROP VIEW $DB.enrich_probe"
[ "$(q "EXISTS TABLE $DB.chain_installed")" = 0 ] || fail "apply-all installed the ingest chain in the middle of a first load"
[ "$(q "SELECT count() FROM system.projections WHERE database = '$DB'")" = 0 ] || fail "apply-all declared projections in the middle of a first load"
[ "$(q "SELECT count() FROM $DB.schema_migrations WHERE name = '$last'")" = 1 ] || fail "$last did not run over the restored data"
[ "$(q "SELECT groupArray(day) FROM $DB.backfill_progress WHERE step = 'gtfs'")" = "['2026-11-07']" ] || fail "the restored GTFS days were not recorded as loaded"

rm "$W/gtfs.down"
load "$W/bin/flaky" && fail "a failed state query did not stop the load"
[ "$(rows)" = 1 ] || fail "a failed state query emptied the database"
[ "$(q "SELECT count() FROM $DB.first_load WHERE stage = 'history'")" = 3 ] || fail "a failed state query re-ran the history stage"

# The live chain has run for a while when the backfill fails: the newest
# snapshot is today's, and the retry must still start where the history ended.
touch "$W/backfill.down"
load && fail "the backfill failed and the load exited 0"
grep -qx 'history: already done' "$W/out" || fail "the history stage ran again"
deploy() { (cd "$W" && CH_DB=$DB CH_CLIENT="$CH" ./scripts/apply-all.sh > "$W/apply-all.out" 2>&1) || fail "apply-all failed: $(tail -3 "$W/apply-all.out")"; }
projections() { q "SELECT count() FROM system.projections WHERE database = '$DB'"; }
deploy
[ "$(projections)" = 0 ] || fail "a deploy during the backfill declared projections before the copy was published"
q "INSERT INTO $DB.siri_snapshot_seen VALUES ('$(date -u +%Y/%m/%d)/08/00')"
rm "$W/backfill.down"
# And the publish fails: a bucket that is not there.
PUBLISH="$S3/stride-first-load-no-such-bucket/x/" load && fail "the publish failed and the load exited 0"
got=$(tr '\n' ' ' < "$W/backfill-from")
[ "$got" = "2026-11-07 2026-11-07 " ] || fail "the backfill started from: $got, want 2026-11-07 both times"
[ "$(projections)" -gt 0 ] || fail "a failed publish held back the projections"
load || fail "the load did not resume"
load || fail "a finished load failed"
[ "$(grep -c 'already done' "$W/out")" = 6 ] || fail "a finished load ran a stage again"

# A copy already where the publish goes, which this server did not make.
curl -sf -T "$W/out" "$URL/foreign/.backup" > /dev/null
q "INSERT INTO $DB.first_load (stage, status) VALUES ('publish', 'started')"
PUBLISH="$URL/foreign/" load && fail "took a copy this server did not make for its own"

# A publish whose BACKUP finished after its client gave up.
load || fail "publishing again over a complete copy failed: $(grep -m1 -o 'BACKUP_ALREADY_EXISTS' "$W/out")"
echo "first-load: ok"
