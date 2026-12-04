#!/usr/bin/env bash
# Runs jobs/scripts/image-prune.sh against a fake docker CLI.
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
prune=$here/../../jobs/scripts/image-prune.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

cat >"$work/docker" <<'FAKE'
#!/usr/bin/env bash
log=${FAKE_LOG:?}
case "$1 ${2:-}" in
"image prune") echo "image prune $*" >>"$log" ;;
"ps -aq") printf 'c1\nc2\n' ;;
"inspect --format")
    for c in "${@:4}"; do
        case $c in c1) echo sha256:live ;; c2) echo sha256:caddy ;; esac
    done ;;
"images --no-trunc")
    printf '%s\t%s\n' \
        'ghcr.io/jubstaaa/app:aaaa' sha256:rollback \
        'ghcr.io/jubstaaa/app:bbbb' sha256:live \
        'glitchtip/glitchtip:6' sha256:live \
        'alpine:3.20' sha256:alpine \
        'caddy:<none>' sha256:oldcaddy \
        'caddy:<none>' sha256:caddy ;;
"image rm") echo "rm $3" >>"$log" ;;
*) echo "unexpected: $*" >&2; exit 2 ;;
esac
FAKE
chmod +x "$work/docker"

export FAKE_LOG=$work/calls.log
: >"$FAKE_LOG"
DOCKER=$work/docker "$prune" >"$work/out"

check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

check "dangling layers are pruned" grep -q '^image prune' "$FAKE_LOG"
check "an unused third-party image is removed" grep -qx 'rm alpine:3.20' "$FAKE_LOG"
check "an unused untagged image is removed by id" grep -qx 'rm sha256:oldcaddy' "$FAKE_LOG"
check "an image a container uses stays, under any tag" bash -c "! grep -q 'glitchtip\|sha256:caddy\$' '$FAKE_LOG'"
check "app images stay, rollback tag included" bash -c "! grep -q 'jubstaaa' '$FAKE_LOG'"

exit $((failures > 0))
