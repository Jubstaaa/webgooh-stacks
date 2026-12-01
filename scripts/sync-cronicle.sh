#!/usr/bin/env bash
# Sync the Cronicle events in jobs/events to a Cronicle server through its API.
#   sync-cronicle.sh plan    report what would be created or updated, and drift; writes nothing
#   sync-cronicle.sh apply   create missing events, update drifted ones
# Events are matched by title. Events that exist in Cronicle but not in the repo are
# only reported, never deleted. Categories must already exist and are referenced by
# title. An event whose title changed lists the old title in "replaces": when only the
# old one exists it is updated in place under the new title (same id, same history),
# when both exist the sync refuses to act. params.script_file is inlined as params.script; ${NOTIFY_EMAIL} in a value
# is replaced from the environment.
# Environment: CRONICLE_API_KEY (needs create_events and edit_events), NOTIFY_EMAIL,
# CRONICLE_URL (default https://cron.webgooh.tech). The key goes into a 0600 header
# file, never into the arguments, the output or the log.
set -Eeuo pipefail

mode=${1:-plan}
[[ $mode == plan || $mode == apply ]] || { echo "usage: $0 plan|apply" >&2; exit 2; }
: "${CRONICLE_API_KEY:?set CRONICLE_API_KEY}"
: "${NOTIFY_EMAIL:?set NOTIFY_EMAIL}"

here=$(cd "$(dirname "$0")/.." && pwd)
jobs=$here/jobs
url=${CRONICLE_URL:-https://cron.webgooh.tech}
curl_bin=${CRONICLE_CURL:-curl}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf 'X-API-Key: %s\n' "$CRONICLE_API_KEY" >"$work/header"

api() {
    local path=$1 body=${2:-}
    local -a args=(-sS --fail --max-time 30 -H "@$work/header" -H 'Content-Type: application/json')
    [[ -z $body ]] || args+=(--data-binary @-)
    local response
    response=$(printf '%s' "$body" | "$curl_bin" "${args[@]}" "$url/api/app/$path/v1") || { echo "::error::$path failed" >&2; return 1; }
    [[ $(jq -r '.code' <<<"$response") == 0 ]] || { echo "::error::$path: $(jq -r '.description // "error"' <<<"$response")" >&2; return 1; }
    printf '%s' "$response"
}

desired_event() {
    local file=$1 script_file script_path=/dev/null
    script_file=$(jq -r '.params.script_file // empty' "$file")
    [[ -z $script_file ]] || script_path=$jobs/$script_file
    jq -cS --arg email "$NOTIFY_EMAIL" --rawfile script "$script_path" --argjson cats "$categories" '
        walk(if type == "string" then gsub("\\$\\{NOTIFY_EMAIL\\}"; $email) else . end)
        | del(.replaces)
        | .category = ($cats[.category] // error("unknown category " + .category))
        | if .params.script_file then .params.script = $script | del(.params.script_file) else . end' "$file"
}

drift_of() {
    jq -n --argjson want "$1" --argjson live "$2" '
        [$want | to_entries[] | select(.key != "params") | select($live[.key] != .value) | .key]
        + [$want.params // {} | to_entries[] | select($live.params[.key] != .value) | "params." + .key] | join(", ")'
}

categories=$(api get_categories | jq -c '[.rows[] | {key: .title, value: .id}] | from_entries')
schedule=$(api get_schedule '{"limit":1000}')
declare -A seen=()
failures=0

live_by_title() { jq -c --arg title "$1" '.rows[] | select(.title == $title)' <<<"$schedule"; }

push_update() {
    [[ $mode == plan ]] || api update_event "$(jq -c --arg id "$1" '. + {id: $id}' <<<"$2")" >/dev/null || failures=1
}

for file in "$jobs"/events/*.json; do
    want=$(desired_event "$file")
    title=$(jq -r '.title' <<<"$want")
    seen[$title]=1
    live=$(live_by_title "$title")
    old_live=""
    while IFS= read -r old; do
        [[ -n $old ]] || continue
        seen[$old]=1
        old_live+=$(live_by_title "$old")$'\n'
    done < <(jq -r '.replaces[]?' "$file")
    old_live=${old_live%$'\n'}
    if [[ -n $live && -n $old_live ]]; then
        echo "::error::$title and the event it replaces both exist; remove one in Cronicle first" >&2
        failures=1
    elif [[ -n $old_live ]]; then
        echo "rename: $(jq -r .title <<<"$old_live") -> $title ($(drift_of "$want" "$old_live" | jq -r .))"
        push_update "$(jq -r .id <<<"$old_live" | head -1)" "$want"
    elif [[ -z $live ]]; then
        echo "create: $title"
        [[ $mode == plan ]] || api create_event "$want" >/dev/null || failures=1
    elif [[ -z $(drift_of "$want" "$live" | jq -r .) ]]; then
        echo "in sync: $title"
    else
        echo "update: $title ($(drift_of "$want" "$live" | jq -r .))"
        push_update "$(jq -r .id <<<"$live")" "$want"
    fi
done

while IFS= read -r title; do
    [[ -n ${seen[$title]:-} ]] || echo "not in the repo (left alone): $title"
done < <(jq -r '.rows[].title' <<<"$schedule")

exit "$failures"
