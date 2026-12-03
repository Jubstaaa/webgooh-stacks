#!/usr/bin/env bats
# release-site.sh against a temporary sites root.

setup() {
    root="$BATS_TEST_TMPDIR/sites"
    state="$BATS_TEST_TMPDIR/state"
    mkdir -p "$root"
    script="$BATS_TEST_DIRNAME/../lib/release-site.sh"
}

publish() {
    bash "$script" prepare "$root" "$state" site "$1" >/dev/null
    mkdir -p "$root/_releases/site/$1"
    echo "$1" >"$root/_releases/site/$1/index.html"
    bash "$script" activate "$root" "$state" site "$1" "${2:-5}"
}

@test "the first run keeps the existing directory as the initial release" {
    mkdir -p "$root/site"
    echo old >"$root/site/index.html"
    publish r1
    [ "$(readlink "$root/site")" = "_releases/site/r1" ]
    [ "$(cat "$root/_releases/site/initial/index.html")" = old ]
    grep -qx 'PREVIOUS=initial' "$state/site/release.env"
}

@test "rollback switches back to the previous release" {
    publish r1
    publish r2
    bash "$script" rollback "$root" "$state" site || true
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "only the newest releases are kept, never the live or the previous one" {
    for r in r1 r2 r3 r4; do publish "$r" 2; done
    [ -d "$root/_releases/site/r4" ]
    [ -d "$root/_releases/site/r3" ]
    [ ! -d "$root/_releases/site/r1" ]
}

@test "preparing the live release again does not take the site down" {
    publish r1
    run bash "$script" prepare "$root" "$state" site r1
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "a non-numeric keep is refused before the live link moves" {
    publish r1
    bash "$script" prepare "$root" "$state" site r2 >/dev/null
    mkdir -p "$root/_releases/site/r2"
    echo r2 >"$root/_releases/site/r2/index.html"
    run bash "$script" activate "$root" "$state" site r2 five
    [ "$status" -ne 0 ]
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "prepare prints the live release's name for --link-dest" {
    publish r1
    run bash "$script" prepare "$root" "$state" site r2
    [ "$status" -eq 0 ]
    [ "$output" = r1 ]
}

@test "the release record lives outside the upload directory" {
    publish r1
    publish r2
    [ -f "$state/site/release.env" ]
    [ -f "$state/site/history" ]
    [ ! -e "$root/_releases/site/release.env" ]
    [ ! -e "$root/_releases/site/history" ]
}

@test "an uploaded symlink is never activated as a release" {
    publish r1
    mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
    echo planted >"$BATS_TEST_TMPDIR/elsewhere/index.html"
    ln -s "$BATS_TEST_TMPDIR/elsewhere" "$root/_releases/site/evil"
    run bash "$script" activate "$root" "$state" site evil 5
    [ "$status" -ne 0 ]
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "a planted record in the upload directory cannot steer a rollback" {
    publish r1
    publish r2
    printf 'PREVIOUS=../../../etc\n' >"$root/_releases/site/release.env"
    run bash "$script" rollback "$root" "$state" site
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "dot names are refused as releases" {
    for name in . ..; do
        run bash "$script" prepare "$root" "$state" site "$name"
        [ "$status" -ne 0 ]
    done
    [ -d "$root/_releases/site" ] || [ ! -e "$root/_releases" ]
}

@test "stray symlinks and files in the upload directory are cleaned, not followed" {
    publish r1
    mkdir -p "$BATS_TEST_TMPDIR/target"
    echo keep >"$BATS_TEST_TMPDIR/target/precious"
    ln -s "$BATS_TEST_TMPDIR/target" "$root/_releases/site/link"
    echo x >"$root/_releases/site/stray"
    publish r2
    [ ! -e "$root/_releases/site/link" ]
    [ ! -e "$root/_releases/site/stray" ]
    [ "$(cat "$BATS_TEST_TMPDIR/target/precious")" = keep ]
}

@test "an old record in the upload directory is carried over once" {
    mkdir -p "$root/_releases/site/r0"
    echo r0 >"$root/_releases/site/r0/index.html"
    ln -s _releases/site/r0 "$root/site"
    printf 'r0\n' >"$root/_releases/site/history"
    publish r1
    grep -qx r0 "$state/site/history"
    [ -d "$root/_releases/site/r0" ]
}
