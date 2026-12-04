#!/usr/bin/env bash
# Releases one image tag of an app on this host. Run by deploy-app.sh (the forced
# command of the app's deploy key), never directly by a CI runner. Configuration
# comes from the environment, which deploy-app.sh builds from the host's own
# /opt/<app>/deploy.env plus the tag and digest the caller asked for:
#   APP_DIR SERVICE CONTAINER IMAGE TAG HEALTH_URL           required
#   REGISTRY_USER REGISTRY_TOKEN                             private images
#   SQLITE_DBS KEEP_SNAPSHOTS RESTORE_SNAPSHOT               SQLite snapshots
#   DIGEST                                                   deploy by image digest
# The compose file is the one deploy-stacks installed in APP_DIR; this script never
# changes it. It deploys TAG behind compose's health gate, rolls back to the
# previously running tag if it never becomes healthy, and records the release in
# APP_DIR/release.env (prune-images.sh reads it afterwards to know which tags to keep).
#
# With SQLITE_DBS (whitespace-separated paths inside APP_DIR), each database is
# copied with SQLite's online backup API to APP_DIR/snapshots/<name>-<running
# tag>-<UTC>.sqlite before the new tag starts, and a rollback puts that copy back
# before the previous tag starts again. RESTORE_SNAPSHOT=true (a manual rollback)
# also starts TAG on the newest snapshot taken while TAG was running.
#
# With DIGEST (sha256:...), IMAGE@DIGEST is pulled and tagged locally as
# IMAGE:TAG, compose starts it without pulling, and the running container must
# have that image's ID, or the release is rolled back. A tag re-pushed after the
# image was tested therefore cannot ship. The digest is recorded in release.env,
# and a rollback restarts the previous release from its recorded digest.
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
[[ -z "$new_digest" || "$new_digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
    fail "image-digest must be sha256:<64 hex characters>, got '$new_digest'"

# A throwaway Docker config: other apps' deploys leave expired registry tokens in
# the shared ~/.docker/config.json, and a registry rejects a pull that presents one.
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

# Prints the digest release.env records for <tag>, if any.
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

# Points the local <image>:<tag> at <image>@<digest>, pulling it if it is not here.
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

# healthy <tag> [digest]: with a digest, compose must start exactly that image.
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
# Empty on an app's first release: nothing runs, so there is nothing to roll back to.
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
    # A re-run of a finished manual rollback would discard every write made since.
    [[ "$prev" != "$new" ]] || fail "$new is already running; refusing to restore its snapshot again"
    for db in "${dbs[@]}"; do
        snap=$(snapshots_of "$db" "$new" | sed -n 1p) || fail "could not list the snapshots of $db"
        [[ -n "$snap" ]] || fail "no snapshot of $db was taken while $new was running; nothing restored"
        wanted+=("$db=$snap")
    done
fi

# GHCR can take up to a minute after a push before it serves the new manifest,
# answering "not found" meanwhile; wait for it instead of failing the release.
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
    # Not listable, but traversable by the databases' owners, who write and read the snapshots.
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
    # Only once the release is live, so a short keep-snapshots never removes a snapshot
    # a restore still needs and retention can never take the service down.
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
    # restore_all leaves the databases as they were when it fails, so starting the
    # previous tag anyway is no worse than before snapshots existed.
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
