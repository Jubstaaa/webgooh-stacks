#!/bin/bash
set -Eeuo pipefail
echo "trap: kill $$"
tag=$(sed -n 's/^IMAGE_TAG=//p' /opt/ec-bot/release.env)
[[ $tag =~ ^[0-9a-f]{40}$ ]] || { echo "no released ec-bot image in /opt/ec-bot/release.env" >&2; exit 1; }
exec docker run --rm --init --env-file /opt/ec-bot/.env "ghcr.io/jubstaaa/ec-bot:$tag"
