#!/usr/bin/env bash
set -Eeuo pipefail

export RESTIC_REPOSITORY=${RESTIC_REPOSITORY:-rclone:spaces:webgooh-backups/restic}
export RESTIC_PASSWORD_FILE=${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}
export RCLONE_CONFIG=${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}
RESTIC=${RESTIC:-restic}
SQLITE=${SQLITE:-sqlite3}
OPT=${OPT:-/opt}
STAGE=${STAGE:-/var/lib/restic-stage}
LOG=${LOG:-/var/log/restic-backup.log}
HOST_TAG=webgooh

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG"; }
fail() {
    log "FAILED: $*"
    exit 1
}

log "=== start ==="
rm -rf "$STAGE"
install -d -m 0700 "$STAGE"

snapshot_db() {
    local name=$1 src=$2 res
    [[ -f $src ]] || fail "missing database $src"
    "$SQLITE" "$src" ".backup '$STAGE/$name.sqlite'" || fail "sqlite .backup $name"
    res=$("$SQLITE" "$STAGE/$name.sqlite" 'PRAGMA integrity_check;')
    [[ $res == ok ]] || fail "integrity_check $name: $res"
}
snapshot_db acw "$OPT/acw/data/payload-data/acw.db"
snapshot_db webgooh "$OPT/webgooh/data/webgooh.db"
snapshot_db standup-mr "$OPT/standup-mr/data/standup.db"
snapshot_db beszel "$OPT/beszel/data/data.db"
log "database snapshots taken"

"$RESTIC" backup --host "$HOST_TAG" --tag nightly --one-file-system \
    --exclude cache \
    --exclude "$OPT/digitalocean" \
    --exclude "$OPT/containerd" \
    --exclude '*.db' --exclude '*.db-wal' --exclude '*.db-shm' --exclude '*.db.bak*' \
    --exclude "$OPT/*/snapshots" \
    --exclude '*.failed-*' \
    "$OPT" "$STAGE" >>"$LOG" 2>&1 || fail "restic backup"

"$RESTIC" ls latest --host "$HOST_TAG" --tag nightly >"$STAGE/listing" 2>>"$LOG" || fail "restic ls"
for must in "$OPT/acw/.env" "$OPT/proxy/config/current" \
    "$STAGE/acw.sqlite" "$STAGE/webgooh.sqlite" "$STAGE/standup-mr.sqlite" "$STAGE/beszel.sqlite"; do
    grep -qxF "$must" "$STAGE/listing" || fail "missing from the snapshot: $must"
done
grep -qE "^$OPT/proxy/config/certs/.*\.key$" "$STAGE/listing" || fail "missing from the snapshot: origin certificate keys"
log "snapshot holds every sentinel"

"$RESTIC" forget --host "$HOST_TAG" --tag nightly --keep-daily 30 --keep-monthly 12 --prune >>"$LOG" 2>&1 ||
    fail "restic forget --prune"
rm -rf "$STAGE"
log "ok: $("$RESTIC" snapshots --host "$HOST_TAG" --tag nightly --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))') snapshots kept"
