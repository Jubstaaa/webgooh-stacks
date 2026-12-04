#!/usr/bin/env bash
# Installed as /usr/local/bin/cronicle-image-prune and run weekly by Cronicle through
# the forced command of image_prune_key. Removes dangling layers and the third-party
# images no container uses. The apps' own images (ghcr.io/jubstaaa/*) are left to
# deploy-app, which keeps the live and the rollback tag of each app; a plain
# `docker image prune -a` would delete the rollback image too.
set -Eeuo pipefail

DOCKER=${DOCKER:-docker}
OWN_IMAGES=ghcr.io/jubstaaa/

"$DOCKER" image prune -f

declare -A in_use=()
while IFS= read -r id; do
    [[ -n $id ]] && in_use[$id]=1
done < <("$DOCKER" ps -aq | xargs -r "$DOCKER" inspect --format '{{.Image}}')

removed=0
while IFS=$'\t' read -r ref id; do
    [[ $ref == "$OWN_IMAGES"* || -n ${in_use[$id]:-} ]] && continue
    # An untagged image kept only by its digest has no name to remove it by.
    target=$ref
    [[ $ref == *"<none>"* ]] && target=$id
    if "$DOCKER" image rm "$target" >/dev/null; then
        echo "removed $ref"
        removed=$((removed + 1))
    fi
done < <("$DOCKER" images --no-trunc --format '{{.Repository}}:{{.Tag}}{{"\t"}}{{.ID}}')

echo "removed $removed unused third-party images"
