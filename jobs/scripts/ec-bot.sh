#!/bin/bash
set -Eeuo pipefail
echo "trap: kill $$"
# shellcheck source=/dev/null
. /opt/ec-bot/registry.env
export DOCKER_CONFIG=/opt/ec-bot/docker
printf '%s' "$GHCR_READ_TOKEN" | docker login ghcr.io -u Jubstaaa --password-stdin >/dev/null
unset GHCR_READ_TOKEN
exec docker run --rm --init --env-file /opt/ec-bot/.env ghcr.io/jubstaaa/ec-bot:9ddb18a8dec18678a6a7a410348983a96506f127
