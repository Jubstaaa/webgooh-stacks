#!/usr/bin/env bash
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
    target=$ref
    [[ $ref == *"<none>"* ]] && target=$id
    if "$DOCKER" image rm "$target" >/dev/null; then
        echo "removed $ref"
        removed=$((removed + 1))
    fi
done < <("$DOCKER" images --no-trunc --format '{{.Repository}}:{{.Tag}}{{"\t"}}{{.ID}}')

echo "removed $removed unused third-party images"
