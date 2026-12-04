#!/bin/bash
set -Eeuo pipefail
echo "trap: kill $$"
# Runs the image the last ec-bot release pulled (deploy-app recorded its tag in
# release.env). No registry login here: the pull happened at release time with the
# deploy's short-lived token.
tag=$(sed -n 's/^IMAGE_TAG=//p' /opt/ec-bot/release.env)
[[ $tag =~ ^[0-9a-f]{40}$ ]] || { echo "no released ec-bot image in /opt/ec-bot/release.env" >&2; exit 1; }
exec docker run --rm --init --env-file /opt/ec-bot/.env "ghcr.io/jubstaaa/ec-bot:$tag"
