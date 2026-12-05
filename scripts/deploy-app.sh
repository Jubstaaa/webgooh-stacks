#!/usr/bin/env bash
set -Eeuo pipefail

OPT=${DEPLOY_APP_OPT:-/opt}
LIB=${DEPLOY_APP_LIB:-/usr/local/lib/webgooh-stacks}

die() {
    echo "::error::$*" >&2
    exit 1
}

[[ $# -eq 1 && $1 =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "the forced command takes one app name"
app=$1
dir=$OPT/$app
[[ -f $dir/deploy.env ]] || die "$app is not installed on this host"

read -r -a words <<<"${SSH_ORIGINAL_COMMAND:-}"
[[ ${words[0]:-} == release && ${#words[@]} -ge 2 && ${#words[@]} -le 4 ]] ||
    die "expected: release <tag> [<sha256:digest>|-] [restore]"
tag=${words[1]}
digest=${words[2]:--}
restore=${words[3]:-}
[[ $tag =~ ^[A-Za-z0-9._-]{1,128}$ ]] || die "invalid tag"
[[ $digest == - || $digest =~ ^sha256:[0-9a-f]{64}$ ]] || die "invalid digest"
[[ -z $restore || $restore == restore ]] || die "the last word can only be 'restore'"
[[ $digest == - ]] && digest=""

conf() { sed -n "s/^$1=//p" "$dir/deploy.env" | tail -n 1; }

registry_user=""
registry_token=""
if [[ $(conf PRIVATE_IMAGE) == true ]]; then
    IFS= read -r registry_user || die "a private image needs a registry user on stdin"
    IFS= read -r registry_token || die "a private image needs a registry token on stdin"
    [[ $registry_user =~ ^[A-Za-z0-9-]{1,39}(\[bot\])?$ ]] || die "invalid registry user"
fi
exec </dev/null

image=$(conf IMAGE)
kind=$(conf KIND)
[[ $kind == job || -f $dir/docker-compose.yml ]] || die "$app is not installed on this host"
keep_images=$(conf KEEP_IMAGES)
keep_images=${keep_images:-2}
[[ $keep_images =~ ^[0-9]+$ ]] || die "KEEP_IMAGES in $dir/deploy.env must be a whole number"

if [[ $kind == job ]]; then
    [[ -z $restore ]] || die "a job has no snapshots to restore"
    APP_DIR=$dir IMAGE=$image TAG=$tag DIGEST=$digest \
        REGISTRY_USER=$registry_user REGISTRY_TOKEN=$registry_token \
        bash "$LIB/release-job.sh"
else
    APP_DIR=$dir SERVICE=$(conf SERVICE) CONTAINER=$(conf CONTAINER) IMAGE=$image TAG=$tag DIGEST=$digest \
        HEALTH_URL=$(conf HEALTH_URL) SQLITE_DBS=$(conf SQLITE_DBS) KEEP_SNAPSHOTS=$(conf KEEP_SNAPSHOTS) \
        RESTORE_SNAPSHOT=$([[ -n $restore ]] && echo true || echo false) \
        REGISTRY_USER=$registry_user REGISTRY_TOKEN=$registry_token \
        bash "$LIB/release-app.sh"
fi

if ((keep_images > 0)); then
    bash "$LIB/prune-images.sh" "$dir" "$image" "$keep_images" ||
        echo "::warning::image prune failed; old images remain on disk"
fi
