#!/usr/bin/env bash
# Installed as /usr/local/bin/cronicle-restic-restore-test and run monthly by Cronicle
# through the forced command of restic_restore_test_key. A backup is only as good as a
# restore: this checks the repository, reads back a tenth of its data, restores the
# latest snapshot's databases and irreplaceable files into a scratch directory and
# verifies them. It writes nothing outside that directory.
set -Eeuo pipefail

export RESTIC_REPOSITORY=${RESTIC_REPOSITORY:-rclone:spaces:webgooh-backups/restic}
export RESTIC_PASSWORD_FILE=${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}
export RCLONE_CONFIG=${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}
RESTIC=${RESTIC:-restic}
SQLITE=${SQLITE:-sqlite3}
OPT=${OPT:-/opt}
STAGE=${STAGE:-/var/lib/restic-stage}
HOST_TAG=webgooh

fail() {
    echo "FAILED: $*"
    exit 1
}

"$RESTIC" check --read-data-subset=10% || fail "restic check"

target=$(mktemp -d /var/tmp/restic-restore-test.XXXXXX)
trap 'rm -rf "$target"' EXIT
"$RESTIC" restore latest --host "$HOST_TAG" --tag nightly --target "$target" \
    --include "$STAGE" --include "$OPT/acw/.env" --include "$OPT/proxy/config" ||
    fail "restic restore"

for name in acw webgooh standup-mr beszel; do
    db=$target$STAGE/$name.sqlite
    [[ -s $db ]] || fail "restored database missing: $name"
    [[ $("$SQLITE" "$db" 'PRAGMA integrity_check;') == ok ]] || fail "restored database corrupt: $name"
done
[[ -s $target$OPT/acw/.env ]] || fail "restored file missing: $OPT/acw/.env"
compgen -G "$target$OPT/proxy/config/certs/*.key" >/dev/null || fail "restored origin certificate keys missing"

echo "restore test passed: 4 databases intact, .env and origin keys present"
