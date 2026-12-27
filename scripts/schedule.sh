#!/usr/bin/env bash
# The recurring jobs, for a host without cron. In Hasadna's cluster this is the
# one container of the jobs pod, started after scripts/apply-all.sh. One process
# runs them all, so the locks between them are ordinary flock(1) locks, as on the
# AWS node, and a new version's pod starts only after the old one has stopped.
#
#   first load   at start, retried every ten minutes until it has finished
#   catch-up     after it, and at :17 every hour
#   GTFS         at 04:20 UTC every day
#
# The ticks run nothing until the first load has backfilled: both mint ids, and
# between two attempts at the load no lock is held to keep them out. After the
# backfill they are safe, so a publish that keeps failing holds nothing back.
#
#   scripts/schedule.sh            run forever
#   scripts/schedule.sh tick HH:MM start what is due at that minute, and return
set -uo pipefail
cd "$(dirname "$0")/.." || exit
LOCKS=${LOCK_DIR:-/tmp}
# scripts/first-load.sh takes the catch-up's lock, so a tick during a load does not run.
export FIRST_LOAD_LOCK=$LOCKS/stride-catchup

run() {
  local name=$1 lock=$2
  shift 2
  flock -n "$LOCKS/$lock" "$@" 2>&1 | sed -u "s/^/[$name] /"
}

first_load() {
  until run first-load stride-first-load ./scripts/first-load.sh; do sleep 600; done
}

backfilled() {
  [ "$(${CH_CLIENT:-clickhouse client} --query "
    SELECT argMax(status, at) = 'done' FROM \`${CH_DB:-stride}\`.first_load
    WHERE stage = 'backfill'" < /dev/null 2> /dev/null)" = 1 ]
}

tick() {
  case $1 in ??:17|04:20) backfilled || return 0 ;; *) return 0 ;; esac
  case $1 in ??:17) run catchup stride-catchup ./ingest/catchup.sh & ;; esac
  case $1 in 04:20) run gtfs stride-gtfs ./ingest/gtfs.sh & ;; esac
  wait
}

if [ "${1:-}" = tick ]; then
  tick "$2"
  exit
fi

# Stopping passes the signal on. As a container's first process bash ignores
# SIGTERM it has no trap for, and the jobs would be killed without their own
# traps running: first-load.sh's is what starts the refresh chain again.
trap 'trap "" TERM INT; kill -TERM 0; wait; exit 143' TERM INT

# In this order: first-load.sh does nothing when another job holds its lock.
{ first_load; run catchup stride-catchup ./ingest/catchup.sh; } &
while :; do
  # In the background, so a signal does not wait for the minute to end.
  sleep $((60 - $(date +%s) % 60)) & wait $!
  tick "$(date -u +%H:%M)" &
done
