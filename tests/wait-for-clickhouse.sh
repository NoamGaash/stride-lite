#!/usr/bin/env bash
# scripts/wait-for-clickhouse.sh with a client that refuses the first few
# connections, the way ClickHouse does while it loads its tables.
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
cat > "$DIR/client" <<STUB
#!/bin/sh
n=\$(cat "$DIR/n" 2>/dev/null || echo 0); echo \$((n + 1)) > "$DIR/n"
[ "\$n" -ge 3 ]
STUB
chmod +x "$DIR/client"
run() { CH_CLIENT=$DIR/client CH_WAIT_SECONDS=0 CH_WAIT_TRIES=$1 ./scripts/wait-for-clickhouse.sh 2>/dev/null; }

run 10 || fail "gave up on a server that answered on the fourth try"
rm "$DIR/n"
run 2 && fail "reported ready a server that never answered"

# The deploy applies the schema after the restart, and apply-all.sh waits before
# its first query.
awk '/^ *(RESTART_CHANGED=1 )?\.\/deploy\/aws\/bin\/install-node-config.sh/ {i=NR} /^ *\.\/scripts\/apply-all.sh/ {a=NR}
     END { exit !(i && a && i < a) }' deploy/aws/bin/deploy.sh \
  || fail "deploy/aws/bin/deploy.sh applies the schema before installing the config that may restart ClickHouse"
awk '/^\.\/scripts\/wait-for-clickhouse.sh/ && !w {w=NR} /\$CH_CLIENT|apply-schema.sh/ && !q {q=NR}
     END { exit !(w && q && w < q) }' scripts/apply-all.sh \
  || fail "scripts/apply-all.sh queries ClickHouse before waiting for it"

echo "wait-for-clickhouse: ok"
