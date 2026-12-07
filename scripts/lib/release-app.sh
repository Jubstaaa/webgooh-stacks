#!/usr/bin/env bash
set -euo pipefail

# shellcheck source-path=SCRIPTDIR source=snapshots.sh
source "$(dirname "${BASH_SOURCE[0]}")/snapshots.sh"

: "${APP_DIR:?}" "${SERVICE:?}" "${CONTAINER:?}" "${IMAGE:?}" "${TAG:?}" "${HEALTH_URL:?}"
service="$SERVICE"
container="$CONTAINER"
image="$IMAGE"
new="$TAG"
health_url="$HEALTH_URL"
registry_user="${REGISTRY_USER:-}"
new_digest="${DIGEST:-}"

check_snapshot_inputs

stop_app() {
    IMAGE_TAG="$TAG" docker compose stop "$SERVICE"
}
[[ -z "$new_digest" || "$new_digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
    fail "image-digest must be sha256:<64 hex characters>, got '$new_digest'"

DOCKER_CONFIG=$(mktemp -d)
export DOCKER_CONFIG
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
if [[ -n "$registry_user" ]]; then
    printf '%s' "${REGISTRY_TOKEN:?registry-user is set but the token is empty}" |
        docker login "${image%%/*}" -u "$registry_user" --password-stdin >/dev/null
fi

cd "$app_dir"

exec 9>.deploy.lock
flock -n 9 || fail "another deploy of $app_dir is running"

recorded_digest() {
    [[ -f release.env ]] || return 0
    local key value tag="" previous=""
    while IFS='=' read -r key value; do
        case "$key" in
        IMAGE_TAG) [[ "$value" == "$1" ]] && tag=1 ;;
        PREVIOUS_TAG) [[ "$value" == "$1" ]] && previous=1 ;;
        IMAGE_DIGEST) [[ -n "$tag" ]] && echo "$value" && return 0 ;;
        PREVIOUS_DIGEST) [[ -n "$previous" ]] && echo "$value" && return 0 ;;
        esac
    done <release.env
    return 0
}

pin() {
    local tag="$1" digest="$2"
    docker image inspect "$image@$digest" >/dev/null 2>&1 || docker pull "$image@$digest" || return 1
    docker tag "$image@$digest" "$image:$tag"
}

runs_digest() {
    local digest="$1" want got
    want=$(docker image inspect --format '{{.Id}}' "$image@$digest") || return 1
    got=$(docker inspect --format '{{.Image}}' "$container") || return 1
    [[ -n "$want" && "$got" == "$want" ]] && return 0
    echo "::error::$container runs image $got, not $image@$digest ($want); refusing it"
    return 1
}

healthy() {
    local tag="$1" digest="${2:-}"
    if [[ -z "$digest" ]]; then
        IMAGE_TAG="$tag" docker compose up -d --wait --wait-timeout 120 "$service" &&
            curl -fsS -o /dev/null --max-time 10 "$health_url"
        return
    fi
    pin "$tag" "$digest" &&
        IMAGE_TAG="$tag" docker compose up -d --wait --wait-timeout 120 --pull never "$service" &&
        runs_digest "$digest" &&
        curl -fsS -o /dev/null --max-time 10 "$health_url"
}

prev=$(docker inspect --format '{{.Config.Image}}' "$container" 2>/dev/null | sed 's/.*://') || true
prev_digest=""
[[ -z "$prev" ]] || prev_digest=$(recorded_digest "$prev")
[[ -z "$prev_digest" || "$prev_digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
    fail "release.env records a malformed digest '$prev_digest' for $prev"
echo "deploying $image:$new${new_digest:+@$new_digest} (running: ${prev:-nothing}${prev_digest:+@$prev_digest})"
if ((${#dbs[@]})) && [[ -n "$prev" && ! "$prev" =~ ^[A-Za-z0-9._-]+$ ]]; then
    fail "cannot name snapshots after the running tag '$prev'; deploy by tag first"
fi

wanted=()
if [[ "$restore_snapshot" == true ]]; then
    [[ "$prev" != "$new" ]] || fail "$new is already running; refusing to restore its snapshot again"
    for db in "${dbs[@]}"; do
        snap=$(snapshots_of "$db" "$new" | sed -n 1p) || fail "could not list the snapshots of $db"
        [[ -n "$snap" ]] || fail "no snapshot of $db was taken while $new was running; nothing restored"
        wanted+=("$db=$snap")
    done
fi

pull_new() {
    if [[ -n "$new_digest" ]]; then
        docker pull "$image@$new_digest"
    else
        IMAGE_TAG="$new" docker compose pull "$service"
    fi
}
for attempt in 1 2 3 4 5 6; do
    pull_new && break
    if ((attempt == 6)); then
        echo "::error::the registry never served $image:$new${new_digest:+@$new_digest}"
        exit 1
    fi
    echo "pull attempt $attempt failed; retrying in 20s"
    sleep 20
done

if ((${#dbs[@]})); then
    [[ -L "$snapshot_dir" ]] && fail "$snapshot_dir is a symlink"
    [[ -d "$snapshot_dir" ]] || mkdir "$snapshot_dir" || fail "could not create $snapshot_dir"
    chmod 711 "$snapshot_dir"
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    for db in "${dbs[@]}"; do
        snapshot "$db" "${prev:-initial}" "$stamp"
    done
fi

if ((${#wanted[@]})) && ! restore_all "${wanted[@]}"; then
    echo "::error::could not restore the snapshots of $new; it was not started"
    [[ -z "$prev" ]] || healthy "$prev" "$prev_digest" || echo "::error::$prev did not come back either; production is likely down"
    exit 1
fi

if healthy "$new" "$new_digest"; then
    rm -f docker-compose.yml.prev
    {
        echo "IMAGE_TAG=$new"
        [[ -z "$new_digest" ]] || echo "IMAGE_DIGEST=$new_digest"
        [[ -z "$prev" ]] || echo "PREVIOUS_TAG=$prev"
        [[ -z "$prev_digest" ]] || echo "PREVIOUS_DIGEST=$prev_digest"
        echo "DEPLOYED_AT=$(date -u +%FT%TZ)"
    } >release.env
    for db in "${dbs[@]}"; do
        prune_snapshots "$db"
    done
    exit 0
fi

echo "::error::$new failed its health check${prev:+; rolling back to $prev}"
IMAGE_TAG="$new" docker compose logs --tail 200 "$service" || true
if ((${#taken[@]})); then
    pairs=()
    for db in "${!taken[@]}"; do
        pairs+=("$db=${taken[$db]}")
    done
    restore_all "${pairs[@]}" ||
        echo "::error::COULD NOT RESTORE THE DATABASE SNAPSHOTS; $prev starts on the databases $new left behind"
fi
if [[ -z "$prev" ]]; then
    echo "::error::this was the first release, so there is nothing to roll back to"
elif healthy "$prev" "$prev_digest"; then
    echo "::error::rolled back; production is serving $prev"
else
    echo "::error::ROLLBACK TO $prev FAILED; production is likely down"
    IMAGE_TAG="$prev" docker compose logs --tail 200 "$service" || true
fi
exit 1
