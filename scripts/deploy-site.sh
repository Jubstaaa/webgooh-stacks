#!/usr/bin/env bash
set -Eeuo pipefail

ROOT=${DEPLOY_SITE_ROOT:-/opt/proxy/sites}
STATE=${DEPLOY_SITE_STATE:-/opt/stacks/sites}
LIB=${DEPLOY_SITE_LIB:-/usr/local/lib/webgooh-stacks}
RRSYNC=${DEPLOY_SITE_RRSYNC:-/usr/bin/rrsync}

die() {
    echo "::error::$*" >&2
    exit 1
}

[[ $# -eq 1 && $1 =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "the forced command takes one site name"
site=$1
command=${SSH_ORIGINAL_COMMAND:-}

if [[ $command == "rsync --server "* ]]; then
    releases=$ROOT/_releases/$site
    [[ -d $releases ]] || die "run prepare first"
    exec "$RRSYNC" -wo -munge "$releases"
fi

read -r -a words <<<"$command"
release_name() { [[ $1 =~ ^[A-Za-z0-9._-]{1,128}$ && $1 != . && $1 != .. ]] || die "invalid release name"; }
case "${words[0]:-}:${#words[@]}" in
prepare:2)
    release_name "${words[1]}"
    exec bash "$LIB/release-site.sh" prepare "$ROOT" "$STATE" "$site" "${words[1]}"
    ;;
activate:3)
    release_name "${words[1]}"
    exec bash "$LIB/release-site.sh" activate "$ROOT" "$STATE" "$site" "${words[1]}" "${words[2]}"
    ;;
rollback:1)
    exec bash "$LIB/release-site.sh" rollback "$ROOT" "$STATE" "$site"
    ;;
*)
    die "expected: prepare <release> | activate <release> <keep> | rollback | an rsync upload"
    ;;
esac
