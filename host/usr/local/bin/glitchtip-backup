#!/usr/bin/env bash
set -Eeuo pipefail

readonly DIR=/opt/glitchtip/backups
readonly KEEP=7

stamp=$(date -u +%Y%m%dT%H%M%SZ)
file="$DIR/glitchtip-$stamp.dump"

docker exec glitchtip-postgres pg_dump -U glitchtip -d glitchtip -Fc -f "/backups/glitchtip-$stamp.dump"
docker exec glitchtip-postgres pg_restore --list "/backups/glitchtip-$stamp.dump" >/dev/null
chmod 600 "$file"

find "$DIR" -name 'glitchtip-*.dump' -printf '%T@ %p\n' | sort -rn | tail -n +$((KEEP + 1)) | cut -d' ' -f2- | xargs -r rm --
echo "backup ok: $file ($(du -h "$file" | cut -f1))"
