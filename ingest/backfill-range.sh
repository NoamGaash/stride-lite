#!/usr/bin/env bash
# Loads every SIRI snapshot between two dates, so the database holds the whole
# archive rather than whatever the dump happened to contain.
#
#   ./ingest/backfill-range.sh 2026-05-30 2026-11-02
#
# Oldest first, for the reason up.sh gives: a ride's scheduled_start_time is an
# argMin over its earliest observation, so loading forwards reaches the rows the
# live loop would have written.
#
# Enriches after each day instead of once at the end, because the enrichment's
# dedup reads the landing table whole and the landing table is what grows.
#
# The landing rows are then KEPT. They are the only local copy of what was
# downloaded, and enrich-once.sql reads nothing but them, so keeping them is
# what makes a repair local instead of a second download out of Hasadna's
# bucket. DROP_LANDING=1 asks for the old behaviour; drop_month says why not to.
#
# ENRICH=0 loads the landing table and stops there, which is what
# ingest/catchup.sh wants: the live chain in ingest/enrich.sql reads the landing
# table whole every minute and will pick the rows up itself. Enriching here is
# for a cold load with that chain stopped — the two must not run at once, since
# the chain assigns ids as max(id) + row_number() and two concurrent passes hand
# out the same ones.
#
# So with ENRICH=1 this script stops the chain itself rather than asking the
# operator to remember. A warning was not enough: a run with the chain left on
# corrupted every day from 2026-07-26 on,
# duplicating up to 5.6M rows a day and — because both passes started from the
# same max(id) — handing one id to two different readings, which makes `id` not
# a key. ingest/verify.sql is the gate that catches it; this is what prevents it.
#
# Resumable: a day that already has its snapshots is skipped on the count rather
# than re-read, because confirming a day otherwise costs 1,440 file headers.
set -euo pipefail

CH_DB=${CH_DB:-stride}
CH=${CH_CLIENT:-clickhouse client}
here="$(cd "$(dirname "$0")" && pwd)"

from=${1:?usage: backfill-range.sh <from YYYY-MM-DD> <to YYYY-MM-DD>}
to=${2:?}

# A healthy requester writes about 1,430 snapshots a day. Below this a day is
# partial and worth asking S3 about again.
MIN_SNAPSHOTS=${MIN_SNAPSHOTS:-1400}
ENRICH=${ENRICH:-1}
# Off by default: see drop_month for why keeping them is worth the disk.
DROP_LANDING=${DROP_LANDING:-0}

ch() { $CH --database "$CH_DB" "$@"; }

# The refreshable views this run has to silence: discovered rather than listed,
# so one added later is covered without touching this script, and skipping those
# already Disabled so the restart puts back exactly what was running. Starting a
# view somebody stopped on purpose would be this script changing state that is
# not its own.
refreshable_views() {
  ch --query "
    SELECT view FROM system.view_refreshes
    WHERE database = '$CH_DB' AND status != 'Disabled' FORMAT TSV"
}

stopped_views=""

restart_views() {
  [ -n "$stopped_views" ] || return 0
  for v in $stopped_views; do
    ch --query "SYSTEM START VIEW \`$v\`" || echo "  WARNING: could not restart view $v" >&2
  done
  echo "restarted the refresh chain"
  stopped_views=""
}

# Stops the chain and waits for whatever refresh is already in flight, because
# SYSTEM STOP VIEW prevents the next refresh and does not cancel the running one.
stop_views() {
  stopped_views=$(refreshable_views)
  [ -n "$stopped_views" ] || return 0
  for v in $stopped_views; do
    ch --query "SYSTEM STOP VIEW \`$v\`"
  done
  local waited=0 running
  while :; do
    running=$(ch --query "
      SELECT count() FROM system.view_refreshes
      WHERE database = '$CH_DB' AND status = 'Running'")
    [ "$running" = 0 ] && break
    [ "$waited" -ge 1800 ] && { echo "a refresh has been running for 30 min; giving up rather than racing it" >&2; exit 1; }
    echo "  waiting for $running refresh(es) already in flight"
    sleep 30
    waited=$((waited + 30))
  done
  echo "stopped the refresh chain for the duration of this backfill"
}

# The landing rows for a month are the only local copy of what was downloaded,
# and enrich-once.sql reads nothing else — so while they are here, re-enriching
# a day costs nothing and reaches no network. Dropping them turns any later
# mistake into a second download from somebody else's bucket.
#
# That trade is not close. A month of landing rows is about 2.8 GiB, so the whole
# archive is tens of GiB; re-fetching a month is thousands of files out of a
# non-profit's S3, billed to them and not to us. So this does nothing unless
# asked, and refuses when asked about a month it cannot verify: discarding the
# local copy of data already known to be damaged is how a cheap repair becomes
# an expensive one.
drop_month() {
  local part=$1
  [ "$DROP_LANDING" = 1 ] || return 0
  [ "$part" = "$(date -u +'%Y/%m')" ] && return 0
  local n
  n=$(ch --query "SELECT count() FROM system.parts WHERE database='$CH_DB' AND table='siri_vehicle_location_raw' AND partition='$part' AND active")
  [ "$n" = 0 ] && return 0

  local first last
  first="${part//\//-}-01"
  last=$(date -u -d "$first + 1 month - 1 day" +%F)
  if ! ch --param_from="$first" --param_to="$last" --queries-file "$here/verify.sql" >/dev/null 2>&1; then
    echo "  NOT dropping landing rows for $part: it does not verify, and they are the only local copy" >&2
    return 0
  fi

  echo "  dropping landing rows for $part"
  ch --query "ALTER TABLE siri_vehicle_location_raw DROP PARTITION '$part'"
}

if [ "$ENRICH" = 1 ]; then
  trap restart_views EXIT INT TERM
  stop_views
fi

day=$from
month=$(date -u -d "$from" +'%Y/%m')
end=$(date -u -d "$to" +%s)

while [ "$(date -u -d "$day" +%s)" -le "$end" ]; do
  this_month=$(date -u -d "$day" +'%Y/%m')
  if [ "$this_month" != "$month" ]; then
    drop_month "$month"
    month=$this_month
  fi

  have=$(ch --query "
    SELECT count() FROM siri_snapshot_seen FINAL
    WHERE siri_snapshot_id LIKE '$(date -u -d "$day" +'%Y/%m/%d')/%'")

  if [ "$have" -ge "$MIN_SNAPSHOTS" ]; then
    echo "$day: $have snapshots already loaded, skipping"
  else
    echo "$day: $have snapshots loaded, fetching"
    # shellcheck disable=SC2046 # the date splits into the three arguments backfill.sh takes
    CH_DB="$CH_DB" CH_CLIENT="$CH" "$here/backfill.sh" $(date -u -d "$day" +'%Y %m %d')
    if [ "$ENRICH" = 1 ]; then
      ch --multiquery --param_day="$day" < "$here/enrich-once.sql"
      # Checked here and not at the end of the range: the failure this guards
      # against duplicates a day at a time, and finding out after three weeks
      # of fetching means re-fetching three weeks.
      ch --param_from="$day" --param_to="$day" --queries-file "$here/verify.sql" >/dev/null
    fi
  fi

  day=$(date -u -d "$day + 1 day" +%F)
done

drop_month "$month"

if [ "$ENRICH" = 1 ]; then
  ch --query "
    SELECT
        min(recorded_at_time) AS earliest,
        max(recorded_at_time) AS latest,
        count() AS rows
    FROM siri_vehicle_location"
else
  ch --query "
    SELECT max(siri_snapshot_id) AS newest_snapshot_loaded
    FROM siri_snapshot_seen FINAL"
fi
