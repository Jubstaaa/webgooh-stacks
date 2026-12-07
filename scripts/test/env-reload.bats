#!/usr/bin/env bats

setup() {
    [ "$(id -u)" -eq 0 ] || skip "needs root: env-reload changes the owner of .env"
    export ENV_RELOAD_OPT=$BATS_TEST_TMPDIR/opt ENV_RELOAD_STATE=$BATS_TEST_TMPDIR/state
    export FAKE_LOG=$BATS_TEST_TMPDIR/docker.log
    mkdir -p "$ENV_RELOAD_OPT/app" "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/docker" <<'FAKE'
#!/usr/bin/env bash
echo "docker $*" >>"$FAKE_LOG"
if [[ "$1" == ps ]]; then printf '%b' "${FAKE_PS:-}"; fi
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/docker"
    export PATH=$BATS_TEST_TMPDIR/bin:$PATH
    printf 'RIOT_API_KEY=one\n' >"$ENV_RELOAD_OPT/app/.env"
    reload=$BATS_TEST_DIRNAME/../../host/usr/local/bin/env-reload
}

@test "a Kamal app's env belongs to its container uid and restarts its containers" {
    FAKE_PS='c1\nc2\n' run "$reload" app 1001
    [ "$status" -eq 0 ]
    [ "$(stat -c '%u %a' "$ENV_RELOAD_OPT/app/.env")" = "1001 400" ]
    grep -qx 'docker ps -q --filter label=service=app' "$FAKE_LOG"
    grep -qx 'docker restart c1 c2' "$FAKE_LOG"
    ! grep -q compose "$FAKE_LOG"
}

@test "an unchanged Kamal env restarts nothing" {
    "$reload" app 1001
    : >"$FAKE_LOG"
    FAKE_PS='c1\n' run "$reload" app 1001
    [ "$status" -eq 0 ]
    [ ! -s "$FAKE_LOG" ]
}

@test "a Kamal app with no running container only records the env" {
    run "$reload" app 1001
    [ "$status" -eq 0 ]
    ! grep -q restart "$FAKE_LOG"
    [ -s "$ENV_RELOAD_STATE/app.sha" ]
}

@test "a uid that is not a number is refused" {
    run "$reload" app nextjs
    [ "$status" -eq 1 ]
    [ ! -e "$FAKE_LOG" ]
}

@test "a compose app keeps a root-only env and is recreated" {
    run "$reload" app
    [ "$status" -eq 0 ]
    [ "$(stat -c '%u %a' "$ENV_RELOAD_OPT/app/.env")" = "0 600" ]
    grep -qx 'docker compose up -d --force-recreate' "$FAKE_LOG"
}
