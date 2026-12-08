#!/usr/bin/env bash
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
notify=$here/../../host/usr/local/bin/notify-failure
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

cat >"$work/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$FAKE_DIR/args"
while [[ $# -gt 0 ]]; do
    [[ $1 == --config ]] && cat "$2" >"$FAKE_DIR/config"
    shift
done
cat >"$FAKE_DIR/mail"
FAKE
cat >"$work/systemctl" <<'FAKE'
#!/usr/bin/env bash
echo "x restic-backup.service - failed"
exit 3
FAKE
chmod +x "$work/curl" "$work/systemctl"

check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

export FAKE_DIR=$work PATH=$work:$PATH CURL=$work/curl
SMTP_USER=u SMTP_PASS=p MAIL_FROM=from@example.org NOTIFY_EMAIL=to@example.org \
    "$notify" restic-backup.service

check "mails the recipient" grep -qx 'to@example.org' "$work/args"
check "requires TLS" grep -qx -- '--ssl-reqd' "$work/args"
check "keeps the password out of the arguments" bash -c "! grep -q '^u:p' '$work/args'"
check "passes the login in a config file" grep -qx 'user = "u:p"' "$work/config"
check "names the unit in the subject" grep -q '^Subject: restic-backup.service failed' "$work/mail"
check "includes the unit status despite its exit code" grep -q 'restic-backup.service - failed' "$work/mail"

if env -u SMTP_PASS SMTP_USER=u MAIL_FROM=f NOTIFY_EMAIL=t "$notify" x.service 2>/dev/null; then
    echo "FAIL refuses to run without the SMTP password"
    failures=$((failures + 1))
else
    echo "ok   refuses to run without the SMTP password"
fi

exit $((failures > 0))
