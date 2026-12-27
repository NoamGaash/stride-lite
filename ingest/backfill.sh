#!/usr/bin/env bash
# Loads a past range of SIRI snapshots. The continuous views in ingest/siri.sql
# only cover the last two hours; anything older comes through here.
#
#   ./ingest/backfill.sh 2026 11 01            # one day
#   ./ingest/backfill.sh 2026 11 01 14         # one hour
#
# Safe to re-run and safe to run while the continuous views are live: the same
# NOT IN filter applies, so an hour already loaded writes nothing.
set -euo pipefail

CH_DB=${CH_DB:-stride}
CH=${CH_CLIENT:-clickhouse client}
year=${1:?usage: backfill.sh <year> <month> <day> [hour]}
month=${2:?}; day=${3:?}; hour=${4:-}
# The archive is read through CloudFront, which cannot list, so the glob names
# every minute and a missing one is a 404 that backfill.sql skips.
#
# A day is read an hour at a time. At max_threads=2, as on the AWS node, one
# query over a day of 2026-12-24 peaked at 646 MiB and one over an hour at
# 139 MiB (measured on 2026-12-27, ClickHouse 26.10.3): the day does not fit
# beside the enrichment under the node's 1.5 GiB, and an hour does.
for h in ${hour:-$(seq -w 0 23)}; do
  glob="$year/$month/$day/$h/{00..59}"
  echo "backfilling $glob"
  sed "s|__GLOB__|$glob|" "$(dirname "$0")/backfill.sql" \
    | $CH --database "$CH_DB" --multiquery
done
$CH --database "$CH_DB" --query "
  SELECT count() AS snapshots_loaded
  FROM siri_snapshot_seen FINAL
  WHERE siri_snapshot_id LIKE '$year/$month/$day/%'"
