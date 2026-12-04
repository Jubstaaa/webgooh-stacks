#!/usr/bin/env bash
# Gate for the stacks and apps: resolve every compose file with dummy values, then
# enforce the stack policy on the resolved model. CI runs it on every pull request and the deploy
# workflow runs it again before shipping.
set -Eeuo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for dir in stacks/*/ apps/*/; do
    stack=$(basename "$dir")
    # A scheduled job (apps/<name>/deploy.env only) has no compose file to check.
    [[ -f $dir/docker-compose.yml ]] || continue
    echo "::group::$stack"
    mkdir -p "$work/$stack"
    cp -R "$dir/." "$work/$stack/"
    sed -E 's/^([A-Z_]+)=$/\1=dummy/' "$dir/.env.example" >"$work/$stack/.env"
    IMAGE_TAG=0000000000000000000000000000000000000000 docker compose --project-directory "$work/$stack" -p "$stack" -f "$work/$stack/docker-compose.yml" \
        config --format json >"$work/$stack.json"
    scripts/policy.sh "$dir" "$work/$stack.json" scripts/policy-exceptions.txt
    echo "::endgroup::"
done
