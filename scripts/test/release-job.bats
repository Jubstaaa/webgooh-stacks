#!/usr/bin/env bats
# release-job.sh against a fake docker CLI.

setup() {
    export PATH="$BATS_TEST_DIRNAME/fakes:$PATH"
    export FAKE_LOG="$BATS_TEST_TMPDIR/calls.log" PULL_RETRY_DELAY=0
    : >"$FAKE_LOG"
    app_dir="$BATS_TEST_TMPDIR/job"
    mkdir -p "$app_dir"
    script="$BATS_TEST_DIRNAME/../lib/release-job.sh"
    digest=sha256:$(printf 'a%.0s' {1..64})
}

job() {
    run env APP_DIR="$app_dir" IMAGE=ghcr.io/me/job "$@" bash "$script"
}

@test "a release pulls the tag and records it with the previous one" {
    echo IMAGE_TAG=old >"$app_dir/release.env"
    job TAG=new
    [ "$status" -eq 0 ]
    grep -qx "docker pull ghcr.io/me/job:new" "$FAKE_LOG"
    grep -qx IMAGE_TAG=new "$app_dir/release.env"
    grep -qx PREVIOUS_TAG=old "$app_dir/release.env"
}

@test "a digest release pulls that digest and tags it" {
    job TAG=new DIGEST="$digest"
    [ "$status" -eq 0 ]
    grep -qx "docker pull ghcr.io/me/job@$digest" "$FAKE_LOG"
    grep -qx "docker tag ghcr.io/me/job@$digest ghcr.io/me/job:new" "$FAKE_LOG"
    grep -qx "IMAGE_DIGEST=$digest" "$app_dir/release.env"
}

@test "a private image logs in with the token on stdin" {
    job TAG=new REGISTRY_USER=octocat REGISTRY_TOKEN=secret
    [ "$status" -eq 0 ]
    grep -q "^docker login ghcr.io -u octocat --password-stdin" "$FAKE_LOG"
    ! grep -q secret "$FAKE_LOG"
}

@test "a malformed digest is refused before anything is pulled" {
    job TAG=new DIGEST=sha256:short
    [ "$status" -eq 1 ]
    ! grep -q "docker pull" "$FAKE_LOG"
}
