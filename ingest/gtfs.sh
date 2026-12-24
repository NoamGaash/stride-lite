#!/usr/bin/env bash
# Load the GTFS feed for a day.
#
#   ./ingest/gtfs.sh 2026 11 03   # that day
#   ./ingest/gtfs.sh              # every day with SIRI and no GTFS, and today
#
# The question is not "what comes after the newest day" but "which days have
# rides and no schedule". The first load brought SIRI up to date from the
# archive and GTFS only for its last day, which left five months of rides with
# no GTFS behind a newest day that looked current; walking forward from it never
# looks back. So the days are read off siri_snapshot_seen instead.
#
# The archive publishes a day's feed at about 00:01 UTC that same day, so today
# is included even before its SIRI lands. A day the archive does not have is
# asked about with HEAD, which downloads nothing, and skipped; any other failure
# stops the run, so a gap is retried on the next run rather than left behind.
#
# MAX_DAYS bounds one run, because each day is a 149 MB read from Hasadna's
# bucket and minutes of CPU: a long gap heals over a few daily runs, or in one
# with MAX_DAYS raised by hand.
#
# The archive is public, so this needs no credentials. ClickHouse reads each
# file straight out of the day's zip in S3 (`zip :: file`), so nothing is
# written to local disk and a failed load leaves nothing behind.
#
# Each file passes through ingest/gtfs-stitch.awk on its way in: some days'
# feeds break a field across lines (stops.txt on 2026-11-28 and -29), and
# a broken row is joined back rather than refused, so the day still loads.
set -euo pipefail
self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")/.."

CH_DB=${CH_DB:-stride}
CH=${CH_CLIENT:-clickhouse client}
MAX_DAYS=${MAX_DAYS:-40}
ARCHIVE=${GTFS_ARCHIVE:-https://openbus-stride-public.s3.eu-west-1.amazonaws.com/gtfs_archive}

load_day() {
  local year=$1 month=$2 day=$3
  local date_iso="$year-$month-$day"
  local zip="$ARCHIVE/$year/$month/$day/israel-public-transportation.zip"

  if [ "$($CH --database "$CH_DB" --param_date="$date_iso" --query "
      SELECT count() FROM backfill_progress WHERE step = 'gtfs' AND day = {date:Date}" < /dev/null)" != 0 ]; then
    echo "== $date_iso is already loaded"
    return 0
  fi

  # Read before anything is staged, so an unreadable day truncates nothing.
  echo "== reading $date_iso"
  $CH --query "SELECT count() FROM s3('$zip :: agency.txt', NOSIGN, 'LineAsString')" </dev/null > /dev/null

  echo "== staging"
  $CH --database "$CH_DB" --multiquery < ingest/gtfs-staging.sql
  for t in agency calendar routes stops trips stop_times; do
    $CH --database "$CH_DB" --query "TRUNCATE TABLE gtfs_raw_$t" </dev/null
    # Lines as they are, the header included: the stitcher counts its columns
    # and drops it, and the table supplies the names.
    $CH --query "SELECT line FROM s3('$zip :: $t.txt', NOSIGN, 'LineAsString') FORMAT TSVRaw" </dev/null \
      | awk -v file="$t.txt" -f ingest/gtfs-stitch.awk \
      | $CH --database "$CH_DB" \
          --query "INSERT INTO gtfs_raw_$t FORMAT CSV" \
          --input_format_allow_errors_num=0
    printf '   %-12s %s rows\n' "$t" "$($CH --database "$CH_DB" --query "SELECT count() FROM gtfs_raw_$t" </dev/null)"
  done

  # A day with rows and no record of a finished load was cut off part way, and
  # its rows go before it is derived again: each step below mints ids from its
  # table's max, so a step that finds its day's rows either skips them or, for
  # the ride stops, adds every one a second time. ALTER ... DELETE rather than
  # DELETE, which a table with projections refuses (gtfs_ride_stop has one).
  if [ "$($CH --database "$CH_DB" --param_date="$date_iso" --query "
      SELECT (SELECT count() FROM gtfs_route WHERE date = {date:Date})
           + (SELECT count() FROM gtfs_stop WHERE date = {date:Date})" < /dev/null)" != 0 ]; then
    echo "== clearing what a load cut off part way left of $date_iso"
    $CH --database "$CH_DB" --param_date="$date_iso" --multiquery <<'SQL'
SET mutations_sync = 2;
ALTER TABLE gtfs_ride_stop DELETE WHERE gtfs_ride_id IN (SELECT id FROM gtfs_ride WHERE gtfs_route_id IN (SELECT id FROM gtfs_route WHERE date = {date:Date}));
ALTER TABLE gtfs_ride DELETE WHERE gtfs_route_id IN (SELECT id FROM gtfs_route WHERE date = {date:Date});
ALTER TABLE gtfs_stop_mot_id DELETE WHERE gtfs_stop_id IN (SELECT id FROM gtfs_stop WHERE date = {date:Date});
ALTER TABLE gtfs_stop DELETE WHERE date = {date:Date};
ALTER TABLE gtfs_route DELETE WHERE date = {date:Date};
SQL
  fi

  echo "== deriving"
  $CH --database "$CH_DB" --param_date="$date_iso" --multiquery < ingest/gtfs.sql

  $CH --database "$CH_DB" --param_date="$date_iso" --query "
  SELECT
      (SELECT count() FROM gtfs_route WHERE date = {date:Date}) AS routes,
      (SELECT count() FROM gtfs_stop WHERE date = {date:Date}) AS stops,
      (SELECT count() FROM gtfs_ride WHERE gtfs_route_id IN
          (SELECT id FROM gtfs_route WHERE date = {date:Date})) AS rides,
      (SELECT count() FROM gtfs_ride_stop WHERE gtfs_ride_id IN
          (SELECT id FROM gtfs_ride WHERE gtfs_route_id IN
              (SELECT id FROM gtfs_route WHERE date = {date:Date}))) AS ride_stops
  FORMAT Vertical"

  # Last: a day is loaded once this row exists, and a load cut off before it is
  # done again, from the step it reached.
  $CH --database "$CH_DB" --param_date="$date_iso" \
      --query "INSERT INTO backfill_progress (step, day) VALUES ('gtfs', {date:Date})" < /dev/null
}

if [ $# -ge 3 ]; then
  load_day "$1" "$2" "$3"
  exit
fi

missing=$($CH --database "$CH_DB" --query "
  SELECT toString(d) FROM (
    SELECT DISTINCT toDate(replaceAll(substring(siri_snapshot_id, 1, 10), '/', '-')) AS d
    FROM siri_snapshot_seen
    UNION DISTINCT SELECT today())
  WHERE d NOT IN (SELECT day FROM backfill_progress WHERE step = 'gtfs')
  ORDER BY d DESC
  FORMAT TSV" </dev/null)
[ -n "$missing" ] || { echo "== up to date"; exit 0; }
echo "== $(echo "$missing" | wc -l) days with no GTFS, loading at most $MAX_DAYS"

loaded=0
for day in $missing; do
  [ "$loaded" -lt "$MAX_DAYS" ] || { echo "== reached MAX_DAYS=$MAX_DAYS, the rest is for the next run"; break; }
  path=$(date -u -d "$day" +%Y/%m/%d)
  if ! curl -sSfI -o /dev/null "$ARCHIVE/$path/israel-public-transportation.zip"; then
    echo "== $day is not in the archive, skipping"
    continue
  fi
  # A fresh shell and not a subshell: inside `|| ...` bash ignores set -e, and a
  # failed download would go on to truncate the staging tables and derive from
  # nothing.
  # shellcheck disable=SC2046
  "$self" $(date -u -d "$day" +'%Y %m %d') || { echo "== $day failed, stopping here" >&2; exit 1; }
  loaded=$((loaded + 1))
done
