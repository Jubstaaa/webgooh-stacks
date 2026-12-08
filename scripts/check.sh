#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for dir in stacks/*/; do
    stack=$(basename "$dir")
    [[ -f $dir/docker-compose.yml ]] || continue
    echo "::group::$stack"
    mkdir -p "$work/$stack"
    cp -R "$dir/." "$work/$stack/"
    sed -E 's/^([A-Z_]+)=$/\1=dummy/' "$dir/.env.example" >"$work/$stack/.env"
    docker compose --project-directory "$work/$stack" -p "$stack" -f "$work/$stack/docker-compose.yml" \
        config --format json >"$work/$stack.json"
    scripts/policy.sh "$dir" "$work/$stack.json" scripts/policy-exceptions.txt
    echo "::endgroup::"
done

# A host/ change is installed by hand; an authorized_keys without the owner
# key would lock root out (it happened once), so refuse it here.
grep -qE '^ssh-ed25519 [A-Za-z0-9+/=]+ owner$' host/root/.ssh/authorized_keys ||
    { echo "::error::host/root/.ssh/authorized_keys has no owner key"; exit 1; }
