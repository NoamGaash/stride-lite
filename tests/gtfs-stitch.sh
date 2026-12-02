#!/usr/bin/env bash
# ingest/gtfs-stitch.awk on the broken stops.txt rows of 2026-11-28, checked by
# parsing its output the way ingest/gtfs.sh does.
#
#   CH_LOCAL="clickhouse local" tests/gtfs-stitch.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CH_LOCAL=${CH_LOCAL:-clickhouse local}
fail() { echo "FAIL: $*" >&2; exit 1; }

# The header (with its BOM), a whole row, the broken one as published, a row
# whose quoted field holds a line break of its own, and CRLF throughout.
feed=$(printf '%s\r\n' \
  $'\xef\xbb\xbfstop_id,stop_code,stop_name,stop_desc,stop_lat,stop_lon,location_type,parent_station,zone_id' \
  '35134,6157,גבעת המבתר,רחוב: מסילת ברזל עיר: ירושלים רציף:  קומה: ,31.805507,35.234281,0,,6157' \
  '35135,6158,גבעת התחמושת (צפון)' \
  'גבעת התחמושת (צפון)' \
  'גבעת התחמושת (צפון)' \
  ',רחוב: מסילת ברזל עיר: ירושלים רציף:  קומה: ,31.799130,35.231968,0,,6158' \
  '1,2,"two' \
  'lines",d,3,4,0,,2')

got=$(printf '%s' "$feed" | awk -v file=stops.txt -f ingest/gtfs-stitch.awk 2> /dev/null \
  | $CH_LOCAL --input-format CSV \
      --structure 'stop_id String, stop_code String, stop_name String, stop_desc String, stop_lat String, stop_lon String, location_type String, parent_station String, zone_id String' \
      --input_format_allow_errors_num=0 \
      --query "SELECT stop_id, stop_lat, zone_id, position(stop_name, '\n') > 0 FROM table FORMAT CSV") \
  || fail "the stitched file does not parse"

want='"35134","31.805507","6157",0
"35135","31.799130","6158",0
"1","3","2",1'
[ "$got" = "$want" ] || fail "got
$got
want
$want"

note=$(printf '%s' "$feed" | awk -v file=stops.txt -f ingest/gtfs-stitch.awk 2>&1 > /dev/null)
[ "$note" = "   stops.txt: joined 3 broken line(s)" ] || fail "reported '$note'"
echo "gtfs-stitch: ok"
