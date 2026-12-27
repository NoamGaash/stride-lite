#!/usr/bin/env bash
# ingest/gtfs.sh loading a two-trip feed from a local S3 (moto), then loading
# it again after a load cut off part way: the day comes out as it did the first
# time, with no ride stop twice and every ride pointing at stops that exist.
#
#   S3=http://127.0.0.1:5000 CH_CLIENT="clickhouse client" tests/gtfs-rederive.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${CH_CLIENT:-clickhouse client}
S3=${S3:?a moto server, e.g. http://127.0.0.1:5000}
DB=gtfs_rederive_$$
BUCKET=stride-gtfs-rederive-public
W=$(mktemp -d)
q() { $CH --database "$DB" --query "$1" < /dev/null; }
trap 'rm -rf "$W"; $CH --query "DROP DATABASE IF EXISTS $DB" < /dev/null' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

python3 -I - "$W/feed.zip" <<'PY'
import sys, zipfile
files = {
  "agency.txt": "agency_id,agency_name,agency_url,agency_timezone,agency_lang,agency_phone,agency_fare_url\n3,Egged,http://x,Asia/Jerusalem,he,,\n",
  "calendar.txt": "service_id,sunday,monday,tuesday,wednesday,thursday,friday,saturday,start_date,end_date\n1,1,1,1,1,1,1,1,20261201,20261231\n",
  "routes.txt": "route_id,agency_id,route_short_name,route_long_name,route_desc,route_type,route_color\n10,3,1,A<->B,10001-1-0,3,\n",
  "stops.txt": "stop_id,stop_code,stop_name,stop_desc,stop_lat,stop_lon,location_type,parent_station,zone_id\n100,1000,A,רחוב: x עיר: ירושלים רציף:  קומה: ,31.1,35.1,0,,1\n101,1001,B,רחוב: y עיר: ירושלים רציף:  קומה: ,31.2,35.2,0,,1\n",
  "trips.txt": "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id,wheelchair_accessible\n10,1,t1,B,0,1,1\n10,1,t2,B,0,1,1\n",
  "stop_times.txt": "trip_id,arrival_time,departure_time,stop_id,stop_sequence,pickup_type,drop_off_type,shape_dist_traveled\n"
    "t1,08:00:00,08:00:00,100,1,0,1,0\nt1,08:10:00,08:10:00,101,2,1,0,900\n"
    "t2,25:00:00,25:00:00,100,1,0,1,0\nt2,25:10:00,25:10:00,101,2,1,0,900\n",
}
with zipfile.ZipFile(sys.argv[1], "w") as z:
    for name, text in files.items():
        z.writestr(name, text)
PY
# Public, as the real archive is: gtfs.sh reads it unsigned.
curl -sf -X PUT -H "x-amz-acl: public-read" "$S3/$BUCKET" > /dev/null || true
curl -sf -T "$W/feed.zip" \
  "$S3/$BUCKET/gtfs_archive/2026/12/01/israel-public-transportation.zip" > /dev/null

CH_DB=$DB CH_CLIENT="$CH" scripts/apply-schema.sh > /dev/null
load() { GTFS_ARCHIVE="$S3/$BUCKET/gtfs_archive" CH_DB=$DB CH_CLIENT="$CH" ingest/gtfs.sh 2026 12 01 > "$W/out" 2>&1 || { cat "$W/out"; fail "the load failed"; }; }
shape() {
  q "SELECT
       (SELECT count() FROM gtfs_route), (SELECT count() FROM gtfs_stop),
       (SELECT count() FROM gtfs_stop_mot_id), (SELECT count() FROM gtfs_ride),
       (SELECT count() FROM gtfs_ride_stop),
       (SELECT count() FROM (SELECT gtfs_ride_id, stop_sequence FROM gtfs_ride_stop GROUP BY ALL HAVING count() > 1)),
       (SELECT countIf(first_gtfs_ride_stop_id NOT IN (SELECT id FROM gtfs_ride_stop)
                    OR last_gtfs_ride_stop_id NOT IN (SELECT id FROM gtfs_ride_stop)) FROM gtfs_ride)
     FORMAT CSV"
}
want=1,2,2,2,4,0,0

load
[ "$(shape)" = "$want" ] || fail "first load: routes,stops,mot_ids,rides,ride_stops,twice,dangling = $(shape), want $want"

load
grep -q "already loaded" "$W/out" || fail "a day recorded as loaded was derived again"
[ "$(shape)" = "$want" ] || fail "loading a finished day again: $(shape), want $want"

# Cut off after the ride stops and before the record that the day is done.
q "DELETE FROM backfill_progress WHERE step = 'gtfs'"
load
[ "$(shape)" = "$want" ] || fail "after a load cut off before its record: $(shape), want $want"

# Cut off after the rides and before their stops.
q "DELETE FROM backfill_progress WHERE step = 'gtfs'"
q "ALTER TABLE gtfs_ride_stop DELETE WHERE 1 SETTINGS mutations_sync = 2"
load
[ "$(shape)" = "$want" ] || fail "after a load cut off before the ride stops: $(shape), want $want"
echo "gtfs-rederive: ok"
