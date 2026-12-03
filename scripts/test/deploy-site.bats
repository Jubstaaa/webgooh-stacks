#!/usr/bin/env bats
# deploy-site.sh, the forced command of a static site's deploy key.

setup() {
    root="$BATS_TEST_TMPDIR/sites"
    mkdir -p "$root"
    rrsync="$BATS_TEST_TMPDIR/rrsync"
    printf '#!/usr/bin/env bash\necho "rrsync $*"\n' >"$rrsync"
    chmod +x "$rrsync"
    export DEPLOY_SITE_ROOT="$root" DEPLOY_SITE_STATE="$BATS_TEST_TMPDIR/state" DEPLOY_SITE_LIB="$BATS_TEST_DIRNAME/../lib" DEPLOY_SITE_RRSYNC="$rrsync"
    script="$BATS_TEST_DIRNAME/../deploy-site.sh"
}

call() {
    SSH_ORIGINAL_COMMAND="$1" run bash "$script" "${2-site}"
}

@test "a release goes through prepare, an rrsync upload and activate" {
    call "prepare r1"
    [ "$status" -eq 0 ]
    call "rsync --server -logDtprc --delete . r1/"
    [ "$status" -eq 0 ]
    [ "$output" = "rrsync -wo -munge $root/_releases/site" ]
    mkdir -p "$root/_releases/site/r1"
    echo r1 >"$root/_releases/site/r1/index.html"
    call "activate r1 5"
    [ "$status" -eq 0 ]
    [ "$(cat "$root/site/index.html")" = r1 ]
}

@test "an upload before the site has a release directory is refused" {
    call "rsync --server . r1/"
    [ "$status" -eq 1 ]
}

@test "anything else is refused" {
    for command in "" "bash" "prepare" "prepare ../x" "prepare .." 'prepare $(id)' "activate r1" "rollback now" "scp -t /root"; do
        call "$command"
        [ "$status" -eq 1 ]
    done
}

@test "the key must name a site" {
    call "prepare r1" "../proxy"
    [ "$status" -eq 1 ]
    call "prepare r1" ""
    [ "$status" -eq 1 ]
}

@test "a real rrsync upload stays inside the site and hard-links unchanged files" {
    [ -x /usr/bin/rrsync ] || skip "rrsync is not installed"
    export DEPLOY_SITE_RRSYNC=/usr/bin/rrsync
    # Stands in for sshd: the remote command becomes SSH_ORIGINAL_COMMAND of the forced command.
    fakessh="$BATS_TEST_TMPDIR/ssh"
    printf '#!/usr/bin/env bash\nwhile [[ $1 == -* ]]; do shift; done; shift\nSSH_ORIGINAL_COMMAND="$*" exec bash %q site\n' "$script" >"$fakessh"
    chmod +x "$fakessh"
    src="$BATS_TEST_TMPDIR/src"
    mkdir -p "$src"
    for release in r1 r2; do
        echo "$release" >"$src/index.html"
        echo same >"$src/static.txt"
        prev=$("$fakessh" host prepare "$release")
        link=()
        [ -z "$prev" ] || link=(--link-dest="/$prev")
        rsync -e "$fakessh" -rlpgoD --checksum --delete "${link[@]}" "$src/" "host:$release/"
        "$fakessh" host activate "$release" 5
    done
    [ "$(cat "$root/site/index.html")" = r2 ]
    [ "$(stat -c %i "$root/_releases/site/r1/static.txt")" = "$(stat -c %i "$root/_releases/site/r2/static.txt")" ]
    run rsync -e "$fakessh" -r "$src/" "host:../../escape/"
    [ "$status" -ne 0 ]
    [ ! -e "$root/escape" ]
    # An uploaded symlink is stored munged, so it points nowhere on the host.
    ln -s /etc/passwd "$src/leak"
    "$fakessh" host prepare r3 >/dev/null
    rsync -e "$fakessh" -rlpgoD "$src/" "host:r3/"
    [ ! -r "$root/_releases/site/r3/leak" ] || [ "$(readlink "$root/_releases/site/r3/leak")" != /etc/passwd ]
}
