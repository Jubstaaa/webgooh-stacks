#!/bin/bash
echo "trap: kill $$"
set -euo pipefail

BUCKET=spaces-crypt:
PREFIX=droplet
KEEP_DAYS=30
LOG=/var/log/droplet-backup.log
RCLONE=(rclone --config /root/.config/rclone/rclone.conf)

STAMP=$(date -u +%Y%m%d-%H%M%SZ)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >>"$LOG"; }
fail() {
    log "FAILED: $*"
    exit 1
}

log "=== start $STAMP ==="
mkdir -p "$WORK/db"

backup_db() {
    local name=$1 src=$2
    [ -f "$src" ] || fail "missing database $src"
    sqlite3 "$src" ".backup '$WORK/db/$name.db'" || fail "sqlite .backup $name"
    local res
    res=$(sqlite3 "$WORK/db/$name.db" 'PRAGMA integrity_check;')
    [ "$res" = ok ] || fail "integrity_check $name: $res"
    log "snapshot $name: $(stat -c%s "$WORK/db/$name.db") bytes, integrity ok"
}

backup_db acw /opt/acw/data/payload-data/acw.db
backup_db webgooh /opt/webgooh/data/webgooh.db
backup_db standup-mr /opt/standup-mr/data/standup.db
backup_db beszel /opt/beszel/data/data.db

tar -czf "$WORK/opt.tar.gz" \
    --exclude='*/cache' \
    --exclude='./digitalocean' \
    --exclude='./containerd' \
    --exclude='*.db' \
    --exclude='*.db-wal' \
    --exclude='*.db-shm' \
    --exclude='*.db.bak*' \
    --exclude='./*/snapshots' \
    --exclude='*.failed-*' \
    -C /opt . || fail "tar /opt"

tar -tzf "$WORK/opt.tar.gz" >"$WORK/opt.list"
log "/opt archive: $(stat -c%s "$WORK/opt.tar.gz") bytes, $(grep -vc '/$' "$WORK/opt.list") files"

for must in \
    proxy/config/current \
    acw/.env; do
    grep -qxF "./$must" "$WORK/opt.list" || fail "sentinel missing from archive: $must"
done
grep -q 'proxy/config/certs/.*\.key' "$WORK/opt.list" || fail "sentinel missing: proxy origin cert keys"
log "sentinels present"

ARCHIVE="$WORK/$PREFIX-$STAMP.tar.gz"
tar -czf "$ARCHIVE" -C "$WORK" db opt.tar.gz
SIZE=$(stat -c%s "$ARCHIVE")

KEY="$BUCKET$PREFIX/$(date -u +%Y/%m)/$PREFIX-$STAMP.tar.gz"
"${RCLONE[@]}" copyto "$ARCHIVE" "$KEY" || fail "upload to $KEY"

REMOTE=$("${RCLONE[@]}" size --json "$KEY" | python3 -c 'import json,sys; print(json.load(sys.stdin)["bytes"])')
[ "$REMOTE" = "$SIZE" ] || fail "size mismatch: local $SIZE, remote $REMOTE"
log "uploaded $KEY ($SIZE bytes)"

"${RCLONE[@]}" delete --min-age "${KEEP_DAYS}d" "$BUCKET$PREFIX/" || log "WARN: prune failed"
"${RCLONE[@]}" rmdirs --leave-root "$BUCKET$PREFIX/" >/dev/null 2>&1 || true

log "ok — $("${RCLONE[@]}" ls "$BUCKET$PREFIX/" | wc -l) archives retained (${KEEP_DAYS}d)"
