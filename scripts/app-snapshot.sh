#!/usr/bin/env bash
# SQLite snapshots for apps that deploy with Kamal, run by the deploy user
# through one sudo rule (host/etc/sudoers.d/app-snapshot). It reuses the
# snapshot library of deploy-app, so names, integrity checks and the owner
# switch are the same:
#   app-snapshot <app> snapshot <running-tag> <keep> <db>...
#   app-snapshot <app> restore <tag> <keep> <db>...   (no container may run)
#   app-snapshot <app> prune <keep> <db>...
set -Eeuo pipefail

OPT=${APP_SNAPSHOT_OPT:-/opt}
LIB=${APP_SNAPSHOT_LIB:-/usr/local/lib/webgooh-stacks}

die() {
    echo "::error::$*" >&2
    exit 1
}

[[ ${1:-} =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "usage: app-snapshot <app> snapshot|restore <tag> <keep> <db>... | prune <keep> <db>..."
app=$1
action=${2:-}
shift 2 || die "missing action"
tag=""
if [[ $action == snapshot || $action == restore ]]; then
    tag=${1:-}
    shift || true
    [[ $tag =~ ^[A-Za-z0-9._-]{1,128}$ ]] || die "invalid tag"
elif [[ $action != prune ]]; then
    die "unknown action '$action'"
fi
(($# >= 2)) || die "expected <keep> and at least one database"
[[ -d $OPT/$app ]] || die "$app is not installed on this host"

APP_DIR=$OPT/$app
KEEP_SNAPSHOTS=$1
shift
SQLITE_DBS="$*"
export APP_DIR KEEP_SNAPSHOTS SQLITE_DBS
# shellcheck source=scripts/lib/snapshots.sh
source "$LIB/snapshots.sh"
check_snapshot_inputs

running() {
    docker ps -q --filter "label=service=$app"
}

stop_app() {
    [[ -z $(running) ]] || {
        echo "::error::$app still has running containers; stop it before a restore"
        return 1
    }
}

case $action in
snapshot)
    [[ -L $snapshot_dir ]] && die "$snapshot_dir is a symlink"
    [[ -d $snapshot_dir ]] || mkdir "$snapshot_dir" || die "could not create $snapshot_dir"
    chmod 711 "$snapshot_dir"
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    for db in "${dbs[@]}"; do
        snapshot "$db" "$tag" "$stamp"
    done
    ;;
restore)
    stop_app || exit 1
    pairs=()
    for db in "${dbs[@]}"; do
        snap=$(snapshots_of "$db" "$tag" | sed -n 1p) || die "could not list the snapshots of $db"
        [[ -n $snap ]] || die "no snapshot of $db was taken while $tag was running; nothing restored"
        pairs+=("$db=$snap")
    done
    restore_all "${pairs[@]}" || exit 1
    ;;
prune)
    for db in "${dbs[@]}"; do
        prune_snapshots "$db"
    done
    ;;
esac
