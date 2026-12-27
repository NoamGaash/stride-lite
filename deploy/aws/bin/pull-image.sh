#!/usr/bin/env bash
# The API's image for the checked-out commit, pulled and named for
# stride-api.service. Run by install-node-config.sh. If CI has not published it
# yet, this fails and the deploy is retried by the timer.
set -euo pipefail
cd "$(dirname "$0")/../../.."
repo=$(git remote get-url origin | sed -E 's#.*github\.com[/:]##; s#\.git$##' | tr '[:upper:]' '[:lower:]')
image=ghcr.io/$repo:$(git rev-parse HEAD)

command -v docker >/dev/null || dnf install -y docker || apt-get install -y docker.io
systemctl enable --now docker
# Each deploy brings an image for its commit, about 400 MB compressed, onto a
# 20 GB root volume, so the ones before it go first or the volume fills and the
# pull fails. The image the API runs now stays until the restart replaces it;
# docker refuses to remove it anyway while its container exists.
running=$(sed -n 's/^STRIDE_IMAGE=//p' "${NODE_ROOT:-}/etc/stride-lite/image.env" 2>/dev/null || true)
docker images --format '{{.Repository}}:{{.Tag}}' "ghcr.io/$repo" |
  grep -vxF -e "$image" -e "${running:-$image}" |
  xargs -r docker rmi > /dev/null 2>&1 || true
docker image prune -f > /dev/null
df -h / | tail -1
docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image"
install -d "${NODE_ROOT:-}/etc/stride-lite"
echo "STRIDE_IMAGE=$image" > "${NODE_ROOT:-}/etc/stride-lite/image.env"
