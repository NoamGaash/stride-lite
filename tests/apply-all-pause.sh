#!/usr/bin/env bash
# scripts/apply-all.sh on a database whose enrichment is busy: a refresh is
# running when the deploy starts, and the first query fails as if the memory
# were full. No refresh runs while the files apply, the
# ones that were running are running again after, and one stopped on purpose
# stays stopped. A wrapper around the client records the probe's state each
# time a file is applied.
#
#   CH_CLIENT="clickhouse client" tests/apply-all-pause.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=pause_$$
W=$(mktemp -d)
q() { $CH --database "$DB" --query "$1" < /dev/null; }
trap 'rm -rf "$W"; $CH --query "DROP DATABASE IF EXISTS $DB SYNC" < /dev/null' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# The first look at the refreshes fails, as every query does while the memory
# is full.
cat > "$W/client" <<WRAP
#!/usr/bin/env bash
case "\$*" in *"status != 'Disabled'"*)
  [ -e "$W/failed" ] || { touch "$W/failed"; echo "MEMORY_LIMIT_EXCEEDED (simulated)" >&2; exit 241; }
esac
case "\$*" in *--multiquery*)
  $CH --query "SELECT view, status FROM system.view_refreshes
               WHERE database = '$DB' AND view = 'enrich_probe' FORMAT TSV" < /dev/null >> "$W/seen"
esac
exec $CH "\$@"
WRAP
chmod +x "$W/client"

CH_DB=$DB CH_CLIENT="$CH" PROJECTIONS=0 ./scripts/apply-schema.sh
q "CREATE TABLE probe_dst (n UInt64) ENGINE = MergeTree ORDER BY n"
# Its name is what tells apply-all the chain is installed; a refresh of it
# runs for minutes.
q "CREATE MATERIALIZED VIEW enrich_probe REFRESH EVERY 1 MINUTE APPEND TO probe_dst AS
   SELECT number AS n FROM numbers(1000) WHERE sleepEachRow(0.5) = 0 SETTINGS max_block_size = 1"
q "CREATE MATERIALIZED VIEW stopped_probe REFRESH EVERY 1 MINUTE APPEND TO probe_dst AS SELECT 1 AS n"
q "SYSTEM STOP VIEW stopped_probe"
for _ in $(seq 20); do
  [ "$(q "SELECT status FROM system.view_refreshes WHERE database = '$DB' AND view = 'enrich_probe'")" = Running ] && break
  sleep 0.5
done

CH_DB=$DB CH_CLIENT="$W/client" ./scripts/apply-all.sh > "$W/out"

[ -s "$W/seen" ] || fail "the wrapper saw no file applied"
! grep -q Running "$W/seen" || fail "a refresh ran while the files applied, in $(grep -c Running "$W/seen") of $(wc -l < "$W/seen") files"
after=$(q "SELECT status FROM system.view_refreshes WHERE database = '$DB' AND view = 'enrich_probe'")
[ "$after" != Disabled ] || fail "enrich_probe was left stopped after the deploy"
kept=$(q "SELECT status FROM system.view_refreshes WHERE database = '$DB' AND view = 'stopped_probe'")
[ "$kept" = Disabled ] || fail "stopped_probe was stopped on purpose and the deploy started it: $kept"
echo "ok: no refresh ran during $(wc -l < "$W/seen") file applies; the running one runs again, the stopped one stays stopped"
