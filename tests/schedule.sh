#!/usr/bin/env bash
# scripts/schedule.sh against stub jobs that record when they ran.
set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/scripts" "$W/ingest" "$W/locks"
cp "$SRC/scripts/schedule.sh" "$W/scripts/"
for job in scripts/first-load ingest/catchup ingest/gtfs; do
  printf '#!/bin/sh\n%s\necho %s >> "%s/ran"\n' \
    "$([ "$job" = scripts/first-load ] && echo 'sleep 1')" "$(basename "$job")" "$W" > "$W/$job.sh"
  chmod +x "$W/$job.sh"
done
export LOCK_DIR=$W/locks
fail() { echo "FAIL: $*" >&2; exit 1; }
ran() { : > "$W/ran"; "$W/scripts/schedule.sh" tick "$1" > /dev/null; sort "$W/ran" | tr '\n' ' '; }

# Nothing runs on a tick until the first load has finished.
[ "$(ran 04:20)" = "" ] || fail "04:20 before the first load finished ran: $(ran 04:20)"
[ "$(ran 05:17)" = "" ] || fail "05:17 before the first load finished ran: $(ran 05:17)"
touch "$W/locks/first-load.done"

[ "$(ran 04:20)" = "gtfs " ] || fail "04:20 ran: $(ran 04:20)"
[ "$(ran 05:17)" = "catchup " ] || fail "05:17 ran: $(ran 05:17)"
[ "$(ran 05:18)" = "" ] || fail "05:18 ran: $(ran 05:18)"

# A tick while the first load holds the catch-up's lock does not catch up.
exec 9> "$W/locks/stride-catchup"; flock 9
[ "$(ran 05:17)" = "" ] || fail "caught up during a first load"
exec 9>&-

# At start: the first load, and only then a catch-up. first-load.sh does
# nothing when the catch-up holds its lock, so the other order skips the load.
rm "$W/locks/first-load.done"; : > "$W/ran"
# Its own process group, so the jobs it started go with it.
setsid "$W/scripts/schedule.sh" > /dev/null & pid=$!
sleep 3; kill -- -"$pid"
[ "$(tr '\n' ' ' < "$W/ran")" = "first-load catchup " ] || fail "at start ran: $(tr '\n' ' ' < "$W/ran")"
[ -e "$W/locks/first-load.done" ] || fail "a finished first load did not let the ticks run"

echo "schedule: ok"
