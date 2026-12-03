#!/usr/bin/env bash
# Forced command behind every static site's deploy key. Lives on the host as
# /usr/local/bin/deploy-site and is bound to one site per key in authorized_keys:
#   restrict,command="/usr/local/bin/deploy-site <site>" ssh-ed25519 <key> gh-actions-<repo>-deploy
# Accepted input (SSH_ORIGINAL_COMMAND):
#   prepare <release>          prints the live release's name (for --link-dest=/<name>)
#   rsync --server ...         an upload, confined by rrsync to the site's release directory
#   activate <release> <keep>  switches the site to that release
#   rollback                   switches back to the previous release
# Files are served as they are by Caddy, so the key can change the site's content
# and nothing else on the host. rrsync runs with -munge, so an uploaded symlink is
# stored inert and can neither be followed by the release script nor serve a file
# from outside the site; the release record lives outside the upload directory.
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
