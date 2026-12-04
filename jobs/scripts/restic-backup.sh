#!/usr/bin/env bash
# Installed as /usr/local/bin/cronicle-restic-backup and run nightly by Cronicle through
# the forced command of restic_backup_key. Takes consistent SQLite snapshots, then backs
# them up with everything under /opt that cannot be regenerated into the restic
# repository on the private Spaces bucket, through the same rclone remote the old
# archive job uses. restic encrypts, deduplicates and keeps the history; the repository
# password is rendered from Infisical (droplet-deploy / prod / /backups).
set -Eeuo pipefail

export RESTIC_REPOSITORY=${RESTIC_REPOSITORY:-rclone:spaces:webgooh-backups/restic}
export RESTIC_PASSWORD_FILE=${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}
export RCLONE_CONFIG=${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}
RESTIC=${RESTIC:-restic}
SQLITE=${SQLITE:-sqlite3}
OPT=${OPT:-/opt}
# A fixed path, so every snapshot stores the databases at the same place and restic's
# parent snapshot covers them. Named .sqlite: the backup excludes *.db.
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

# A live SQLite file can carry in-flight WAL content, so it is snapshotted with
# .backup instead of copied, and a snapshot that fails integrity_check is refused.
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

# Regenerable, so excluded: image caches, the DigitalOcean agent and containerd trees,
# the live databases (snapshotted above), and the deploy's own pre-migration copies.
"$RESTIC" backup --host "$HOST_TAG" --tag nightly --one-file-system \
    --exclude cache \
    --exclude "$OPT/digitalocean" \
    --exclude "$OPT/containerd" \
    --exclude '*.db' --exclude '*.db-wal' --exclude '*.db-shm' --exclude '*.db.bak*' \
    --exclude "$OPT/*/snapshots" \
    --exclude '*.failed-*' \
    "$OPT" "$STAGE" >>"$LOG" 2>&1 || fail "restic backup"

# Trust the snapshot, not the exit code: the files that exist only on this host must be
# in it. Cloudflare does not hand out an origin certificate's private key a second time.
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
