#!/usr/bin/env bash
# The SIRI archive as Hasadna's CloudFront serves it: it cannot list, so an
# hour is read as its sixty minute names, and a minute the requester missed is
# a 404. Served here from a directory, with the CloudFront address in
# ingest/backfill.sql and ingest/health.sql pointed at it. A backfilled day is
# read an hour at a time, keeps the minutes that exist instead of failing on
# the ones that do not, and the day listing names only files that exist.
#
#   CH_CLIENT="clickhouse client" tests/siri-archive.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
DB=siri_archive_$$
W=$(mktemp -d)
q() { $CH --database "$DB" --query "$1" < /dev/null; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# Three minutes of one hour, 10:00, 10:01 and 10:05, compressed by the client
# the way the requester's files are.
hour=$W/www/stride-siri-requester/2026/12/25/10
mkdir -p "$hour"
for m in 00 01 05; do
  t=2026-12-25T10:$m:00+02:00
  json='{"Siri":{"ServiceDelivery":{"ResponseTimestamp":"'$t'","StopMonitoringDelivery":[{"MonitoredStopVisit":[
    {"RecordedAtTime":"'$t'","MonitoredVehicleJourney":{"LineRef":"1","OperatorRef":"3","VehicleRef":"v1","OriginAimedDepartureTime":"'$t'",
     "FramedVehicleJourneyRef":{"DataFrameRef":"2026-12-25","DatedVehicleJourneyRef":"7"},
     "VehicleLocation":{"Longitude":"34.8","Latitude":"32.1"},"MonitoredCall":{"StopPointRef":"s1","Order":"1"}}}]}]}}}'
  $CH --query "SELECT {j:String} INTO OUTFILE '$hour/$m.br' FORMAT TSVRaw" --param_j="${json//$'\n'/}" < /dev/null
done

port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$W/www" > /dev/null 2>&1 &
server=$!
trap 'kill $server; rm -rf "$W"; $CH --query "DROP DATABASE IF EXISTS $DB" < /dev/null' EXIT
for _ in $(seq 50); do curl -sf -o /dev/null "http://127.0.0.1:$port/" && break; sleep 0.1; done
here() { sed "s|https://open-bus-data.hasadna.org.il/|http://127.0.0.1:$port/|"; }

CH_DB=$DB CH_CLIENT="$CH" PROJECTIONS=0 ./scripts/apply-schema.sh > /dev/null
here < ingest/siri.sql | $CH --database "$DB" --multiquery
q "SYSTEM STOP VIEW siri_ingest_current"; q "SYSTEM STOP VIEW siri_ingest_previous"

# The day, through ingest/backfill.sh, an hour at a time.
mkdir "$W/ingest"; cp ingest/backfill.sh "$W/ingest/"; here < ingest/backfill.sql > "$W/ingest/backfill.sql"
CH_DB=$DB CH_CLIENT="$CH" "$W/ingest/backfill.sh" 2026 12 25 > "$W/out" ||
  fail "a day with missing minutes did not load: $(tail -3 "$W/out")"
[ "$(grep -c '^backfilling' "$W/out")" = 24 ] || fail "read the day in $(grep -c '^backfilling' "$W/out") queries, want 24"
got=$(q "SELECT arrayStringConcat(groupArray(siri_snapshot_id), ' ') FROM (SELECT siri_snapshot_id FROM siri_snapshot_seen FINAL ORDER BY 1)")
[ "$got" = "2026/12/25/10/00 2026/12/25/10/01 2026/12/25/10/05" ] || fail "loaded '$got'"

# The day listing, for the day the snapshots were seen on.
# The listing refreshes as it is created, here with nothing to list, and a name
# it invents breaks the views over it before the file is through.
here < ingest/health.sql | $CH --database "$DB" --multiquery ||
  fail "health.sql did not apply: the listing wrote a name that is not a file"
q "INSERT INTO ingest_day_health (day, snapshots) VALUES ('2026-12-25', 3)"
q "SYSTEM REFRESH VIEW siri_snapshot_listing"; q "SYSTEM WAIT VIEW siri_snapshot_listing"
err=$(q "SELECT exception FROM system.view_refreshes WHERE database = '$DB' AND view = 'siri_snapshot_listing'")
[ -z "$err" ] || fail "listing failed: $err"
got=$(q "SELECT arrayStringConcat(groupArray(siri_snapshot_id), ' ') FROM (SELECT siri_snapshot_id FROM siri_snapshot_listed FINAL ORDER BY 1)")
[ "$got" = "2026/12/25/10/00 2026/12/25/10/01 2026/12/25/10/05" ] || fail "listed '$got'"

# With every listed day done, it asks for one name that is not there.
q "SYSTEM REFRESH VIEW siri_snapshot_listing"; q "SYSTEM WAIT VIEW siri_snapshot_listing"
err=$(q "SELECT exception FROM system.view_refreshes WHERE database = '$DB' AND view = 'siri_snapshot_listing'")
[ -z "$err" ] || fail "listing with nothing to list failed: $err"
echo "PASS: missing minutes are skipped and never listed"
