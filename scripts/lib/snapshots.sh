#!/usr/bin/env bash

app_dir="${APP_DIR%/}"
snapshot_dir="$app_dir/snapshots"
keep_snapshots="${KEEP_SNAPSHOTS:-5}"
restore_snapshot="${RESTORE_SNAPSHOT:-false}"
stamp_glob='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z'
read -r -d '' -a dbs <<<"${SQLITE_DBS:-}" || true
declare -A taken=()

fail() {
    echo "::error::$*"
    exit 1
}

as_owner_of() {
    local file="$1" uid gid
    shift
    read -r uid gid < <(stat -c '%u %g' -- "$file") || return 1
    if [[ "$uid" == "$(id -u)" && "$gid" == "$(id -g)" ]]; then
        "$@"
    else
        setpriv --reuid="$uid" --regid="$gid" --clear-groups -- "$@"
    fi
}

no_symlinks() {
    local db="$1" path
    for path in "$db" "$db-wal" "$db-shm" "$db-journal"; do
        if [[ -L "$path" ]]; then
            echo "::error::$path is a symlink; refusing to touch $db"
            return 1
        fi
    done
}

db_name() {
    local base
    base=$(basename "$1")
    echo "${base%.*}"
}

check_snapshot_inputs() {
    [[ "$keep_snapshots" =~ ^[1-9][0-9]*$ ]] || fail "keep-snapshots must be a whole number of at least 1, got '$keep_snapshots'"
    [[ "$restore_snapshot" == true || "$restore_snapshot" == false ]] || fail "restore-snapshot must be true or false"
    if ((${#dbs[@]} == 0)); then
        [[ "$restore_snapshot" == false ]] || fail "restore-snapshot needs sqlite-snapshot"
        return 0
    fi
    command -v sqlite3 >/dev/null || fail "sqlite-snapshot needs the sqlite3 CLI on the host (apt-get install sqlite3)"
    local db name other
    declare -A names=()
    for db in "${dbs[@]}"; do
        [[ "$db" =~ ^/[A-Za-z0-9._/-]+$ && "$db" != *..* && "$db" == "$app_dir"/* ]] ||
            fail "sqlite-snapshot path '$db' must be an absolute path inside $app_dir"
        no_symlinks "$db" || exit 1
        [[ -f "$db" ]] || fail "sqlite-snapshot database $db does not exist"
        name=$(db_name "$db")
        for other in "${!names[@]}"; do
            [[ "$name" == "$other" || "$name" == "$other"-* || "$other" == "$name"-* ]] &&
                fail "sqlite-snapshot databases '$db' and '${names[$other]}' would share snapshot names"
        done
        names["$name"]="$db"
    done
}

snapshots_of() {
    [[ -d "$snapshot_dir" ]] || return 0
    find "$snapshot_dir" -maxdepth 1 -type f -name "$(db_name "$1")-$2-$stamp_glob.sqlite" |
        while read -r snap; do echo "${snap: -23:16} $snap"; done | sort -r | cut -d' ' -f2-
}

integrity_ok() {
    local result
    result=$(sqlite3 "file:$1?immutable=1" 'pragma integrity_check' 2>&1) || true
    [[ "$result" == ok ]] && return 0
    echo "::error::integrity check of $1: ${result:0:500}"
    return 1
}

snapshot() {
    local db="$1" tag="$2" stamp="$3" snap work
    snap="$snapshot_dir/$(db_name "$db")-$tag-$stamp.sqlite"
    no_symlinks "$db" || fail "could not snapshot $db; the release did not start"
    work=$(mktemp -d "$snapshot_dir/.partial.XXXXXX") || fail "could not create a snapshot work directory"
    if ! { chown "$(stat -c '%u:%g' -- "$db")" "$work" &&
        as_owner_of "$db" sqlite3 "$db" ".timeout 30000" ".backup '$work/snapshot'"; }; then
        rm -rf "$work"
        fail "could not snapshot $db; the release did not start"
    fi
    if ! integrity_ok "$work/snapshot"; then
        rm -rf "$work"
        fail "the snapshot of $db failed its integrity check; the release did not start"
    fi
    if ! { chmod "$(stat -c '%a' -- "$db")" "$work/snapshot" && mv "$work/snapshot" "$snap" && rmdir "$work"; }; then
        rm -rf "$work"
        fail "could not store the snapshot of $db"
    fi
    echo "snapshot $snap"
    taken["$db"]="$snap"
}

prune_snapshots() {
    local list snap
    list=$(snapshots_of "$1" '*') || { echo "::warning::could not list the snapshots of $1"; return 0; }
    while read -r snap; do
        [[ -n "$snap" ]] || continue
        if rm -f -- "$snap"; then
            echo "removed old snapshot $snap"
        else
            echo "::warning::could not remove old snapshot $snap"
        fi
    done < <(tail -n +$((keep_snapshots + 1)) <<<"$list")
}

prepare_restore() {
    local db="$1" snap="$2" mode temp
    no_symlinks "$db" || return 1
    integrity_ok "$snap" || return 1
    mode=$(stat -c '%a' -- "$db") || return 1
    temp=$(as_owner_of "$db" mktemp "$db.restoring.XXXXXX") || { echo "::error::could not create a temporary file next to $db"; return 1; }
    if ! { as_owner_of "$db" cp -- "$snap" "$temp" && as_owner_of "$db" chmod "$mode" "$temp"; }; then
        echo "::error::could not copy $snap next to $db"
        rm -f -- "$temp"
        return 1
    fi
    prepared="$temp"
}

swap_in() {
    local db="$1" temp="$2" stamp="$3" suffix
    as_owner_of "$db" ln -- "$db" "$db.failed-$stamp" || { echo "::error::could not keep $db aside"; return 1; }
    for suffix in -wal -shm -journal; do
        if [[ -e "$db$suffix" ]]; then
            as_owner_of "$db" mv -- "$db$suffix" "$db.failed-$stamp$suffix" ||
                { echo "::error::could not move $db$suffix aside"; return 1; }
        fi
    done
    as_owner_of "$db" mv -f -- "$temp" "$db" || { echo "::error::could not rename the snapshot over $db"; return 1; }
    echo "restored $db (the replaced database is $db.failed-$stamp)"
}

swap_back() {
    local db="$1" stamp="$2" suffix
    [[ -e "$db.failed-$stamp" ]] || return 0
    for suffix in -wal -shm -journal; do
        if [[ -e "$db.failed-$stamp$suffix" ]]; then
            as_owner_of "$db" mv -f -- "$db.failed-$stamp$suffix" "$db$suffix" || return 1
        fi
    done
    as_owner_of "$db" mv -f -- "$db.failed-$stamp" "$db" || return 1
}

restore_all() {
    local stamp pair db i prepared
    local -a pending=() swapped=()
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    for pair in "$@"; do
        db="${pair%%=*}"
        if ! prepare_restore "$db" "${pair#*=}"; then
            echo "::error::$db cannot be restored; no database was changed"
            for i in "${pending[@]}"; do rm -f -- "${i#*=}"; done
            return 1
        fi
        pending+=("$db=$prepared")
    done
    if ! IMAGE_TAG="$TAG" docker compose stop "$SERVICE"; then
        for i in "${pending[@]}"; do rm -f -- "${i#*=}"; done
        return 1
    fi
    for pair in "${pending[@]}"; do
        db="${pair%%=*}"
        swapped+=("$db")
        swap_in "$db" "${pair#*=}" "$stamp" && continue
        for i in "${pending[@]}"; do rm -f -- "${i#*=}"; done
        for db in "${swapped[@]}"; do
            swap_back "$db" "$stamp" ||
                echo "::error::COULD NOT PUT $db BACK; its pre-restore copy is $db.failed-$stamp"
        done
        echo "::error::the restore failed; the databases were put back as they were"
        return 1
    done
}
