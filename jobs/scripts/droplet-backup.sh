#!/bin/bash
echo "trap: kill $$"
# Nightly off-droplet backup: consistent SQLite snapshots plus everything under
# /opt that cannot be regenerated, into a PRIVATE Spaces bucket.
#
# /opt is captured wholesale with a deny-list rather than cherry-picked with an
# allow-list. An allow-list looks tidier and silently misses one-of-a-kind files.
#
# The bucket must stay private: this archive carries .env files (Payload secrets,
# SMTP credentials, the Spaces keys themselves) and the Cloudflare origin
# certificate private keys, which Cloudflare will not hand out a second time.
#
# Media is deliberately excluded — it already lives in Spaces.
set -euo pipefail

# Archives carry .env files and origin-cert private keys, so they are encrypted
# client-side before upload: spaces-crypt is an rclone crypt remote over
# spaces:webgooh-backups/encrypted (objects end in .bin). Its two passwords live in
# rclone.conf (root 600, outside /opt, so not in this archive) and in Infisical
# (project droplet-deploy, prod, /backups). Without them no archive can be restored.
BUCKET=spaces-crypt:
PREFIX=droplet
KEEP_DAYS=30
LOG=/var/log/droplet-backup.log
# Explicit --config: this does not run from a login shell, and a backup that
# silently stops working is the worst kind.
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

# SQLite has to be snapshotted with .backup rather than copied: a live database
# has in-flight WAL content and a plain cp can capture a torn file that only
# reveals itself when you try to restore it. The live .db files are excluded
# from the /opt archive below for the same reason.
backup_db() {
    local name=$1 src=$2
    [ -f "$src" ] || fail "missing database $src"
    sqlite3 "$src" ".backup '$WORK/db/$name.db'" || fail "sqlite .backup $name"
    # A snapshot that fails integrity_check is worse than no snapshot, because
    # it looks like one.
    local res
    res=$(sqlite3 "$WORK/db/$name.db" 'PRAGMA integrity_check;')
    [ "$res" = ok ] || fail "integrity_check $name: $res"
    log "snapshot $name: $(stat -c%s "$WORK/db/$name.db") bytes, integrity ok"
}

backup_db acw /opt/acw/data/payload-data/acw.db
backup_db webgooh /opt/webgooh/data/webgooh.db
backup_db standup-mr /opt/standup-mr/data/standup.db
# Beszel: the metric history is disposable, but the user account, the alert
# configuration and the system fingerprints are not, and this costs a second.
# auxiliary.db is left out on purpose — it holds PocketBase logs, nothing else.
backup_db beszel /opt/beszel/data/data.db

# Regenerable, so excluded: Next's optimized-image caches, the DigitalOcean
# agent's own install tree, containerd state, and the live databases (snapshotted
# above). Also the deploy's pre-migration SQLite snapshots (<app>/snapshots, up to
# 5 per DB) and quarantined <db>.failed-<utc> files: copies of DBs already taken
# above, which would otherwise multiply the archive size. Everything else under
# /opt is config, certificates or hand-written content and goes in.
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

# Listed once into a file rather than re-read per check. Grepping a file also
# avoids `set -o pipefail` turning a successful `grep -q` into a failure: -q
# closes the pipe on first match, tar takes SIGPIPE, and the pipeline "fails".
tar -tzf "$WORK/opt.tar.gz" >"$WORK/opt.list"
log "/opt archive: $(stat -c%s "$WORK/opt.tar.gz") bytes, $(grep -vc '/$' "$WORK/opt.list") files"

# Fail loudly if the files that exist only on this box ever stop being captured.
# These are unreproducible: Cloudflare will not reissue an origin certificate's
# private key.
# proxy/Caddyfile lives in git (Jubstaaa/webgooh-proxy) since 2026-11-20; only
# the deployed release is checked here, the origin keys below are what matter.
for must in \
    proxy/config/current \
    acw/.env; do
    grep -qxF "./$must" "$WORK/opt.list" || fail "sentinel missing from archive: $must"
done
grep -q 'proxy/config/certs/.*\.key' "$WORK/opt.list" || fail "sentinel missing: proxy origin cert keys"
log "sentinels present"

# No meta step anymore: this script, its schedule and every other timed job live
# in Cronicle's storage under /opt/cronicle/data, which the /opt archive above
# already captures — the backup describes its own machinery by construction.

ARCHIVE="$WORK/$PREFIX-$STAMP.tar.gz"
tar -czf "$ARCHIVE" -C "$WORK" db opt.tar.gz
SIZE=$(stat -c%s "$ARCHIVE")

KEY="$BUCKET$PREFIX/$(date -u +%Y/%m)/$PREFIX-$STAMP.tar.gz"
"${RCLONE[@]}" copyto "$ARCHIVE" "$KEY" || fail "upload to $KEY"

# Trust the remote, not the exit code: confirm the object is really there at the
# right size before calling this a backup.
REMOTE=$("${RCLONE[@]}" size --json "$KEY" | python3 -c 'import json,sys; print(json.load(sys.stdin)["bytes"])')
[ "$REMOTE" = "$SIZE" ] || fail "size mismatch: local $SIZE, remote $REMOTE"
log "uploaded $KEY ($SIZE bytes)"

# Retention. Spaces lifecycle rules would do this server-side, but setting one
# needs tooling this box does not have (no aws/s3cmd); rclone is equivalent and
# stays visible right here.
"${RCLONE[@]}" delete --min-age "${KEEP_DAYS}d" "$BUCKET$PREFIX/" || log "WARN: prune failed"
"${RCLONE[@]}" rmdirs --leave-root "$BUCKET$PREFIX/" >/dev/null 2>&1 || true

log "ok — $("${RCLONE[@]}" ls "$BUCKET$PREFIX/" | wc -l) archives retained (${KEEP_DAYS}d)"

