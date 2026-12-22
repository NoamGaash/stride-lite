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
# The ticks run nothing until the first load has finished: both mint ids, and
# between two attempts at the load no lock is held to keep them out.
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
  touch "$LOCKS/first-load.done"
}

tick() {
  [ -e "$LOCKS/first-load.done" ] || return 0
  case $1 in ??:17) run catchup stride-catchup ./ingest/catchup.sh & ;; esac
  case $1 in 04:20) run gtfs stride-gtfs ./ingest/gtfs.sh & ;; esac
  wait
}

if [ "${1:-}" = tick ]; then
  tick "$2"
  exit
fi

# In this order: first-load.sh does nothing when another job holds its lock.
{ first_load; run catchup stride-catchup ./ingest/catchup.sh; } &
while :; do
  sleep $((60 - $(date +%s) % 60))
  tick "$(date -u +%H:%M)" &
done
