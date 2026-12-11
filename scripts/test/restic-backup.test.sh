#!/usr/bin/env bash
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
backup=$here/../../host/usr/local/bin/restic-backup
restore_test=$here/../../host/usr/local/bin/restic-restore-test
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

cat >"$work/restic" <<'FAKE'
#!/usr/bin/env bash
echo "restic $*" >>"$FAKE_LOG"
store=$FAKE_STATE/store
case $1 in
backup)
    rm -rf "$store"
    for a in "$@"; do
        [[ $a == /* && -e $a ]] || continue
        mkdir -p "$store$(dirname "$a")"
        cp -R "$a" "$store$a"
    done ;;
ls)
    (cd "$store" && find . | sed 's|^\.||' | grep -v '^$' | grep -vE "${FAKE_DROP:-^$}") ;;
restore)
    t=""
    while (($#)); do [[ $1 == --target ]] && t=$2; shift; done
    cp -R "$store/." "$t/" ;;
snapshots) echo '[{},{}]' ;;
check | forget) ;;
esac
FAKE
cat >"$work/sqlite3" <<'FAKE'
#!/usr/bin/env bash
case $2 in
.backup*) dst=${2#.backup \'}; cp "$1" "${dst%\'}" ;;
PRAGMA*) grep -q corrupt "$1" && echo "row 1 missing" || echo ok ;;
esac
FAKE
chmod +x "$work/restic" "$work/sqlite3"

setup_opt() {
    opt=$work/opt
    rm -rf "$opt" "$work/state"
    mkdir -p "$opt/acw/data/payload-data" "$opt/webgooh/data" "$opt/standup-mr/data" "$opt/beszel/data" "$work/state"
    for db in acw/data/payload-data/acw webgooh/data/webgooh standup-mr/data/standup beszel/data/data; do
        echo data >"$opt/$db.db"
    done
    echo SECRET=x >"$opt/acw/.env"
    : >"$work/calls.log"
}

run() {
    local script=$1
    env RESTIC="$work/restic" DATABASES="${DATABASES:-$here/../../host/etc/restic/databases}" SQLITE="$work/sqlite3" OPT="$opt" STAGE="$work/stage" LOG="$work/backup.log" \
        FAKE_LOG="$work/calls.log" FAKE_STATE="$work/state" FAKE_DROP="${FAKE_DROP:-}" \
        "$script" >"$work/out" 2>&1
}

expect() {
    local name=$1 want=$2 script=$3 got=0
    run "$script" || got=$?
    if [[ $got == "$want" ]]; then
        echo "ok   $name"
    else
        echo "FAIL $name (exit $got)"
        cat "$work/out"
        failures=$((failures + 1))
    fi
}

setup_opt
expect "a full backup passes" 0 "$backup"
grep -q -- '--keep-daily 30 --keep-monthly 12 --prune' "$work/calls.log" || { echo "FAIL prunes with the retention"; failures=$((failures + 1)); }
grep -q -- "--exclude \*.db " "$work/calls.log" || { echo "FAIL excludes the live databases"; failures=$((failures + 1)); }
expect "the restore test passes on that backup" 0 "$restore_test"

setup_opt
rm "$opt/webgooh/data/webgooh.db"
expect "a missing database fails before any upload" 1 "$backup"
grep -q 'restic backup' "$work/calls.log" && { echo "FAIL uploaded without the database"; failures=$((failures + 1)); }

setup_opt
echo corrupt >"$opt/beszel/data/data.db"
expect "a corrupt database snapshot fails" 1 "$backup"

setup_opt
FAKE_DROP='acw/\.env$' expect "a snapshot without the acw env fails" 1 "$backup"
grep -q 'restic forget' "$work/calls.log" && { echo "FAIL pruned after a bad snapshot"; failures=$((failures + 1)); }

setup_opt
printf '# nothing listed\n' >"$work/empty-list"
DATABASES=$work/empty-list expect "an empty database list fails before any upload" 1 "$backup"
grep -q 'restic backup' "$work/calls.log" && { echo "FAIL uploaded with no databases"; failures=$((failures + 1)); }

setup_opt
DATABASES=$work/missing-list expect "a missing database list fails" 1 "$backup"

setup_opt
printf 'acw ../etc/passwd\n' >"$work/bad-list"
DATABASES=$work/bad-list expect "a path outside /opt is refused" 1 "$backup"

setup_opt
expect "backup for the restore test" 0 "$backup"
DATABASES=$work/empty-list expect "the restore test fails on an empty database list" 1 "$restore_test"

exit $((failures > 0))
