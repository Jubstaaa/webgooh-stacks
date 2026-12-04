#!/usr/bin/env bats
# deploy-app.sh, the forced command of an app's deploy key: what it accepts and what
# it hands to release-app.sh. The release itself is covered by release-app.bats.

setup() {
    opt="$BATS_TEST_TMPDIR/opt"
    lib="$BATS_TEST_TMPDIR/lib"
    mkdir -p "$opt/demo" "$lib"
    : >"$opt/demo/docker-compose.yml"
    conf PRIVATE_IMAGE=false
    # Stand-ins that record what deploy-app passes on.
    cat >"$lib/release-app.sh" <<'STUB'
env | grep -E '^(APP_DIR|SERVICE|CONTAINER|IMAGE|TAG|DIGEST|HEALTH_URL|SQLITE_DBS|KEEP_SNAPSHOTS|RESTORE_SNAPSHOT|REGISTRY_USER|REGISTRY_TOKEN)=' | sort >"$BATS_TEST_TMPDIR/release.env"
STUB
    echo 'echo "prune $*" >"$BATS_TEST_TMPDIR/prune.log"' >"$lib/prune-images.sh"
    echo 'env | grep -E "^(APP_DIR|IMAGE|TAG|DIGEST|REGISTRY_USER)=" | sort >"$BATS_TEST_TMPDIR/job.env"' >"$lib/release-job.sh"
    export DEPLOY_APP_OPT="$opt" DEPLOY_APP_LIB="$lib" BATS_TEST_TMPDIR
    script="$BATS_TEST_DIRNAME/../deploy-app.sh"
    digest=sha256:$(printf 'a%.0s' {1..64})
}

conf() {
    {
        echo IMAGE=ghcr.io/me/demo
        echo SERVICE=app
        echo CONTAINER=demo
        echo HEALTH_URL=http://127.0.0.1:3000/
        echo SQLITE_DBS=
        echo KEEP_SNAPSHOTS=5
        echo KEEP_IMAGES=2
        printf '%s\n' "$@"
    } >"$opt/demo/deploy.env"
}

call() {
    SSH_ORIGINAL_COMMAND="$1" run bash "$script" "${2-demo}"
}

passed() { grep -qxF "$1" "$BATS_TEST_TMPDIR/release.env"; }

@test "a release passes the host settings, the tag and the digest on" {
    call "release abc123 $digest"
    [ "$status" -eq 0 ]
    passed "APP_DIR=$opt/demo"
    passed IMAGE=ghcr.io/me/demo
    passed TAG=abc123
    passed "DIGEST=$digest"
    passed RESTORE_SNAPSHOT=false
    grep -qx "prune $opt/demo ghcr.io/me/demo 2" "$BATS_TEST_TMPDIR/prune.log"
}

@test "a dash means no digest and restore asks for the snapshot rollback" {
    call "release abc123 - restore"
    [ "$status" -eq 0 ]
    passed DIGEST=
    passed RESTORE_SNAPSHOT=true
}

@test "anything but a release is refused" {
    for command in "" "bash" "release" "rm -rf /" "release a b c d"; do
        call "$command"
        [ "$status" -eq 1 ]
    done
    [ ! -e "$BATS_TEST_TMPDIR/release.env" ]
}

@test "a malformed tag, digest or last word is refused" {
    for command in "release ../x" 'release $(id)' "release a sha256:short" "release a - now"; do
        call "$command"
        [ "$status" -eq 1 ]
    done
    [ ! -e "$BATS_TEST_TMPDIR/release.env" ]
}

@test "the key must name an installed app" {
    call "release abc123" other
    [ "$status" -eq 1 ]
    call "release abc123" "../demo"
    [ "$status" -eq 1 ]
    call "release abc123" ""
    [ "$status" -eq 1 ]
}

@test "deploy.env is read, never sourced" {
    conf PRIVATE_IMAGE=false 'SERVICE=$(touch "$BATS_TEST_TMPDIR/ran")'
    call "release abc123"
    [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a private image takes the registry user and token from stdin" {
    conf PRIVATE_IMAGE=true
    SSH_ORIGINAL_COMMAND="release abc123" run bash -c 'printf "octocat\nsecret-token\n" | bash "$1" demo' _ "$script"
    [ "$status" -eq 0 ]
    passed REGISTRY_USER=octocat
    passed REGISTRY_TOKEN=secret-token
}

@test "a private image refuses a malformed registry user" {
    conf PRIVATE_IMAGE=true
    SSH_ORIGINAL_COMMAND="release abc123" run bash -c 'printf "a b\nt\n" | bash "$1" demo' _ "$script"
    [ "$status" -eq 1 ]
}

@test "a job releases through release-job.sh and needs no compose file" {
    rm "$opt/demo/docker-compose.yml"
    conf KIND=job PRIVATE_IMAGE=false
    call "release abc123"
    [ "$status" -eq 0 ]
    grep -qx TAG=abc123 "$BATS_TEST_TMPDIR/job.env"
    [ ! -e "$BATS_TEST_TMPDIR/release.env" ]
    grep -qx "prune $opt/demo ghcr.io/me/demo 2" "$BATS_TEST_TMPDIR/prune.log"
}

@test "a job refuses a snapshot restore" {
    conf KIND=job PRIVATE_IMAGE=false
    call "release abc123 - restore"
    [ "$status" -eq 1 ]
}

@test "an app without a compose file is not installed" {
    rm "$opt/demo/docker-compose.yml"
    call "release abc123"
    [ "$status" -eq 1 ]
}
