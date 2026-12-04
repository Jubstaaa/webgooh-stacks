#!/usr/bin/env bash
# Releases the image of a scheduled job (KIND=job in deploy.env) on this host. Run by
# deploy-app.sh; nothing is started here. The job's own runner (a Cronicle script
# installed from jobs/scripts) runs the tag this records, with no registry login of
# its own: the pull happens now, with the short-lived token of the deploy.
#   APP_DIR IMAGE TAG                required
#   DIGEST                           pull exactly this image and tag it as TAG
#   REGISTRY_USER REGISTRY_TOKEN     private images
set -euo pipefail

: "${APP_DIR:?}" "${IMAGE:?}" "${TAG:?}"
digest="${DIGEST:-}"

fail() {
    echo "::error::$*"
    exit 1
}

[[ -z "$digest" || "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "image-digest must be sha256:<64 hex characters>, got '$digest'"

# A throwaway Docker config, as for the apps: nothing is left logged in on the host.
DOCKER_CONFIG=$(mktemp -d)
export DOCKER_CONFIG
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
if [[ -n "${REGISTRY_USER:-}" ]]; then
    printf '%s' "${REGISTRY_TOKEN:?registry-user is set but the token is empty}" |
        docker login "${IMAGE%%/*}" -u "$REGISTRY_USER" --password-stdin >/dev/null
fi

ref="$IMAGE:$TAG"
[[ -z "$digest" ]] || ref="$IMAGE@$digest"
# GHCR can take up to a minute after a push before it serves the new manifest.
for attempt in 1 2 3 4 5 6; do
    docker pull "$ref" && break
    ((attempt < 6)) || fail "the registry never served $ref"
    echo "pull attempt $attempt failed; retrying in ${PULL_RETRY_DELAY:-20}s"
    sleep "${PULL_RETRY_DELAY:-20}"
done
[[ -z "$digest" ]] || docker tag "$IMAGE@$digest" "$IMAGE:$TAG"

cd "$APP_DIR"
prev=$(sed -n 's/^IMAGE_TAG=//p' release.env 2>/dev/null || true)
{
    echo "IMAGE_TAG=$TAG"
    [[ -z "$digest" ]] || echo "IMAGE_DIGEST=$digest"
    [[ -z "$prev" ]] || echo "PREVIOUS_TAG=$prev"
    echo "DEPLOYED_AT=$(date -u +%FT%TZ)"
} >release.env.new
mv -f release.env.new release.env
echo "released $IMAGE:$TAG for the next run (previous: ${prev:-none})"
