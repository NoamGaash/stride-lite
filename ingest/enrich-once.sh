#!/usr/bin/env bash
# Runs the enrichment over whatever is in siri_vehicle_location_raw: the six
# steps sixty snapshots at a time until none is pending, then the day's
# durations and health. Use it after a backfill, or to catch up without
# waiting for the next refresh.
#
#   CH_DB=stride ingest/enrich-once.sh 2026-06-02
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
day=$1
ch() { ${CH_CLIENT:-clickhouse client} --database "${CH_DB:-stride}" "$@"; }

batch() { ch --query "SELECT pending_from, pending_to FROM siri_feed_batch FORMAT TSV" < /dev/null; }

last=""
while :; do
  now=$(batch)
  [ "${now%%$'\t'*}" != 9999 ] || break
  # A batch none of whose snapshots becomes typed rows would repeat forever.
  if [ "$now" = "$last" ]; then
    echo "enrich-once: snapshots $now stay pending after a pass; leaving them" >&2
    break
  fi
  ch --multiquery < "$here/enrich-steps.sql"
  last=$now
done
ch --multiquery --param_day="$day" < "$here/enrich-once.sql"
