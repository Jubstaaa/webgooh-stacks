#!/usr/bin/env bash
# Runs scripts/sync-cronicle.sh against a fake curl that stands in for the Cronicle
# API: planning writes nothing, apply creates and updates, nothing is deleted, the
# API key never reaches the arguments or the output.
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
sync=$here/../sync-cronicle.sh
events=$(find "$here/../../jobs/events" -name '*.json' | wc -l | tr -d ' ')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

cat >"$work/curl" <<'FAKE'
#!/usr/bin/env bash
set -Eeuo pipefail
url=${*: -1}
endpoint=${url##*/app/}
endpoint=${endpoint%%/*}
printf '%s\n' "$*" >>"$FAKE_STATE/args.log"
body=$(cat)
case $endpoint in
    get_categories) echo '{"code":0,"rows":[{"id":"c-server","title":"Server"},{"id":"c-brief","title":"Brief"},{"id":"general","title":"General"}]}' ;;
    get_schedule) cat "$FAKE_STATE/schedule.json" ;;
    *) printf '%s %s\n' "$endpoint" "$body" >>"$FAKE_STATE/writes.log"; echo '{"code":0,"id":"new"}' ;;
esac
FAKE
chmod +x "$work/curl"

export FAKE_STATE=$work CRONICLE_CURL=$work/curl CRONICLE_URL=https://cron.invalid
export CRONICLE_API_KEY=dummy-key NOTIFY_EMAIL=ops@example.invalid

run() {
    : >"$work/writes.log"
    : >"$work/args.log"
    "$sync" "$@" >"$work/out.log" 2>&1
}

assert() {
    local name=$1
    shift
    if "$@"; then
        echo "ok   $name"
    else
        echo "FAIL $name"
        sed 's/^/     /' "$work/out.log"
        failures=$((failures + 1))
    fi
}

echo '{"code":0,"rows":[]}' >"$work/schedule.json"
run plan
assert "plan reports a create for every event" test "$(grep -c '^create:' "$work/out.log")" = "$events"
assert "plan writes nothing" test ! -s "$work/writes.log"

run apply
assert "apply creates every event" test "$(grep -c '^create_event ' "$work/writes.log")" = "$events"
assert "apply resolves categories to ids" grep -q '"category":"c-server"' "$work/writes.log"
assert "apply inlines script_file as script" grep -q 'restrict,command' "$work/writes.log"
assert "apply substitutes the notify address" grep -q 'ops@example.invalid' "$work/writes.log"
assert "glitchtip backup is created enabled" grep -q '"enabled":1.*"title":"glitchtip backup"' "$work/writes.log"
assert "apply leaves no script_file or placeholder" test "$(grep -c 'script_file\|NOTIFY_EMAIL' "$work/writes.log")" = 0

jq -n '{code: 0, rows: [
    {id: "e1", title: "droplet backup", timeout: 999, category: "c-server"},
    {id: "e2", title: "unmanaged job"}]}' >"$work/schedule.json"
run apply
assert "update targets the existing id" grep -q '^update_event .*"id":"e1"' "$work/writes.log"
assert "update names the drifted field" grep -q '^update: droplet backup (.*timeout' "$work/out.log"
assert "events outside the repo are only reported" grep -q 'not in the repo (left alone): unmanaged job' "$work/out.log"
assert "nothing is deleted" test "$(grep -c '^delete' "$work/writes.log")" = 0
assert "api key never appears in arguments" test "$(grep -c "$CRONICLE_API_KEY" "$work/args.log")" = 0
assert "api key never appears in output" test "$(grep -c "$CRONICLE_API_KEY" "$work/out.log")" = 0

echo "--- rename of the English lesson booking event"
old='{id: "e3", title: "EnglishCentral ders rezervasyonu", timeout: 300, category: "general"}'
jq -n "{code: 0, rows: [$old]}" >"$work/schedule.json"
run plan
assert "plan prints a rename line" grep -q '^rename: EnglishCentral ders rezervasyonu -> EnglishCentral lesson booking' "$work/out.log"
run apply
assert "rename updates the old event by id" grep -q '^update_event .*"title":"EnglishCentral lesson booking".*"id":"e3"' "$work/writes.log"
assert "rename creates no second event" test "$(grep -c '^create_event .*lesson booking' "$work/writes.log")" = 0
assert "replaces is never sent to the API" test "$(grep -c 'replaces' "$work/writes.log")" = 0
assert "the old title is not reported as unmanaged" test "$(grep -c 'left alone: EnglishCentral' "$work/out.log")" = 0

jq -n "{code: 0, rows: [$old, {id: \"e4\", title: \"EnglishCentral lesson booking\"}]}" >"$work/schedule.json"
if run apply; then got=0; else got=1; fi
assert "both titles existing is an error" test "$got" = 1
assert "both titles existing writes nothing for that event" test "$(grep -c 'lesson booking' "$work/writes.log")" = 0

jq -n '{code: 0, rows: []}' >"$work/schedule.json"
run apply
assert "neither title existing creates the new event" grep -q '^create_event .*"title":"EnglishCentral lesson booking"' "$work/writes.log"

exit $((failures > 0))
