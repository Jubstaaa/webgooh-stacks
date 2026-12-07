#!/usr/bin/env bats

setup() {
    [ "$(id -u)" -eq 0 ] || skip "needs root: snapshots switch to the database owner"
    export APP_SNAPSHOT_OPT=$BATS_TEST_TMPDIR/opt
    export APP_SNAPSHOT_LIB=$BATS_TEST_DIRNAME/../lib
    export FAKE_LOG=$BATS_TEST_TMPDIR/docker.log
    mkdir -p "$APP_SNAPSHOT_OPT/app/data" "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/docker" <<'FAKE'
#!/usr/bin/env bash
echo "docker $*" >>"$FAKE_LOG"
if [[ "$1" == ps ]]; then printf '%b' "${FAKE_PS:-}"; fi
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/docker"
    export PATH=$BATS_TEST_TMPDIR/bin:$PATH
    db=$APP_SNAPSHOT_OPT/app/data/main.db
    sqlite3 "$db" 'pragma journal_mode=wal; create table t(v); insert into t values (1);' >/dev/null
    chmod a+x "$BATS_RUN_TMPDIR" "$BATS_RUN_TMPDIR/test" "$BATS_TEST_TMPDIR" "$APP_SNAPSHOT_OPT" "$APP_SNAPSHOT_OPT/app"
    chown -R nobody:nogroup "$APP_SNAPSHOT_OPT/app/data"
    snap=$BATS_TEST_DIRNAME/../app-snapshot.sh
}

value() {
    sqlite3 "$db" 'select group_concat(v) from t'
}

@test "a snapshot is named after the running tag and owned like the database" {
    run "$snap" app snapshot old 3 "$db"
    [ "$status" -eq 0 ]
    file=$(ls "$APP_SNAPSHOT_OPT/app/snapshots"/main-old-*.sqlite)
    [ "$(stat -c %U "$file")" = nobody ]
}

@test "a restore brings back the newest snapshot of the tag" {
    "$snap" app snapshot old 3 "$db"
    sqlite3 "$db" 'insert into t values (2)'
    run "$snap" app restore old 3 "$db"
    [ "$status" -eq 0 ]
    [ "$(value)" = 1 ]
    ls "$APP_SNAPSHOT_OPT/app/data"/main.db.failed-*
}

@test "a restore refuses while a container of the app runs" {
    "$snap" app snapshot old 3 "$db"
    sqlite3 "$db" 'insert into t values (2)'
    FAKE_PS='c1\n' run "$snap" app restore old 3 "$db"
    [ "$status" -eq 1 ]
    [ "$(value)" = "1,2" ]
    grep -qx 'docker ps -q --filter label=service=app' "$FAKE_LOG"
}

@test "a restore without a snapshot of the tag changes nothing" {
    run "$snap" app restore missing 3 "$db"
    [ "$status" -eq 1 ]
    [ "$(value)" = 1 ]
}

@test "prune keeps the newest snapshots" {
    for tag in a b c d; do
        "$snap" app snapshot "$tag" 2 "$db"
        sleep 1
    done
    run "$snap" app prune 2 "$db"
    [ "$status" -eq 0 ]
    [ "$(ls "$APP_SNAPSHOT_OPT/app/snapshots" | wc -l)" -eq 2 ]
    ls "$APP_SNAPSHOT_OPT/app/snapshots"/main-d-*.sqlite
}

@test "a database outside the app directory is refused" {
    run "$snap" app snapshot old 3 /etc/passwd
    [ "$status" -eq 1 ]
}

@test "unknown actions and bad tags are refused" {
    run "$snap" app drop old 3 "$db"
    [ "$status" -eq 1 ]
    run "$snap" app snapshot 'bad tag' 3 "$db"
    [ "$status" -eq 1 ]
    run "$snap" ../etc snapshot old 3 "$db"
    [ "$status" -eq 1 ]
}
