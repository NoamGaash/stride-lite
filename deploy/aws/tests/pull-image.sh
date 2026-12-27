#!/usr/bin/env bash
# deploy/aws/bin/pull-image.sh with docker and systemctl stubbed: on a host
# root that has no /etc/stride-lite yet, as the AWS node had none, and on one
# holding the images of earlier deploys, which go before the new one is pulled
# while the one the API runs stays.
set -euo pipefail
cd "$(dirname "$0")/../../.."
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/bin"
fail() { echo "FAIL: $*" >&2; exit 1; }
printf '#!/bin/sh\nexit 0\n' > "$ROOT/bin/systemctl"
# `docker images` lists $ROOT/images; rmi, prune and pull are recorded in order.
cat > "$ROOT/bin/docker" <<STUB
#!/bin/sh
case "\$1" in
  images) cat "$ROOT/images" 2>/dev/null ;;
  image) [ "\$2" = inspect ] && exit 1; echo "\$*" >> "$ROOT/calls" ;;
  *) echo "\$*" >> "$ROOT/calls" ;;
esac
STUB
chmod +x "$ROOT/bin/"*

PATH=$ROOT/bin:$PATH NODE_ROOT=$ROOT deploy/aws/bin/pull-image.sh > /dev/null \
  || fail "pull-image.sh failed on a host without /etc/stride-lite"
grep -qE '^STRIDE_IMAGE=ghcr\.io/[a-z0-9._-]+/[a-z0-9._-]+:[0-9a-f]{40}$' "$ROOT/etc/stride-lite/image.env" \
  || fail "image.env does not name the commit's image: $(cat "$ROOT/etc/stride-lite/image.env")"

new=$(sed -n 's/^STRIDE_IMAGE=//p' "$ROOT/etc/stride-lite/image.env")
repo=${new%:*}
running=$repo:$(printf 'b%.0s' $(seq 40))
printf '%s\n' "$repo:$(printf 'a%.0s' $(seq 40))" "$running" "$repo:$(printf 'c%.0s' $(seq 40))" "$new" > "$ROOT/images"
echo "STRIDE_IMAGE=$running" > "$ROOT/etc/stride-lite/image.env"
rm "$ROOT/calls"
PATH=$ROOT/bin:$PATH NODE_ROOT=$ROOT deploy/aws/bin/pull-image.sh > /dev/null
want="rmi $repo:$(printf 'a%.0s' $(seq 40)) $repo:$(printf 'c%.0s' $(seq 40))
image prune -f
pull -q $new"
[ "$(cat "$ROOT/calls")" = "$want" ] || fail "want the two older images removed, then the pull; got:
$(cat "$ROOT/calls")"
echo "pull-image: ok"
