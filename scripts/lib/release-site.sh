#!/usr/bin/env bash
# Runs on the host from deploy-site.sh, the forced command of a static site's deploy key.
#   release-site.sh prepare  <sites-root> <state-root> <site> <release>
#   release-site.sh activate <sites-root> <state-root> <site> <release> <keep>
#   release-site.sh rollback <sites-root> <state-root> <site>
#
# Each release lives in <sites-root>/_releases/<site>/<release>; <sites-root>/<site>
# is a relative symlink to the live one, swapped atomically with rename(2), so a
# visitor never sees a half-copied site and the previous release stays one link
# away. Relative links keep resolving inside a container that mounts <sites-root>.
#
# The deploy key can write into _releases/<site> (through rrsync), so nothing this
# script writes as root lives there: the release record and the history are kept in
# <state-root>/<site>, and an uploaded symlink is never followed or trusted as a release.
set -euo pipefail

fail() {
    echo "::error::$*"
    exit 1
}

valid_name() { [[ "$1" =~ ^[A-Za-z0-9._-]{1,128}$ && "$1" != . && "$1" != .. ]]; }

mode="$1"
root="$2"
state_root="$3"
site="$4"
valid_name "$site" || fail "invalid site name"
releases="$root/_releases/$site"
link="$root/$site"
state="$state_root/$site"

current() {
    if [[ -L "$link" ]]; then readlink "$link"; fi
}

switch_to() {
    ln -sfn "$1" "$link.next"
    mv -Tf "$link.next" "$link"
}

# A release the uploader cannot have faked: a real directory, not a symlink.
real_release() { valid_name "$1" && [[ -d "$releases/$1" && ! -L "$releases/$1" ]]; }

install -d -m 0700 "$state"

case "$mode" in
prepare)
    release="$5"
    valid_name "$release" || fail "invalid release name"
    install -d "$releases"
    # Hosts deployed before the record moved out of the upload directory: carry it
    # over once, while it is still the file root wrote.
    for file in history release.env; do
        if [[ ! -e "$state/$file" && -f "$releases/$file" && ! -L "$releases/$file" ]]; then
            cp "$releases/$file" "$state/$file"
        fi
    done
    # The site is still a plain directory: keep it as the initial release and replace
    # it with a link to itself.
    if [[ -d "$link" && ! -L "$link" ]]; then
        mv "$link" "$releases/initial"
        ln -s "_releases/$site/initial" "$link"
        echo initial >>"$state/history"
    fi
    cur=$(current)
    # Re-deploying the live release (a re-run) uploads in place: deleting it first
    # would take the site down until the upload finished.
    [[ "$cur" == "_releases/$site/$release" ]] && exit 0
    rm -rf "${releases:?}/${release:?}"
    # The live release's name, for the caller's rsync --link-dest=/<name>:
    # unchanged files become hard links. rrsync roots the upload at the site's
    # release directory, so the path is anchored there.
    if [[ -n "$cur" ]]; then echo "${cur##*/}"; fi
    ;;
activate)
    release="$5"
    keep="$6"
    [[ "$keep" =~ ^[1-9][0-9]*$ ]] || fail "keep must be a positive whole number"
    real_release "$release" || fail "$release is not an uploaded release"
    [[ -f "$releases/$release/index.html" && ! -L "$releases/$release/index.html" ]] || fail "$release has no index.html"
    prev=$(current)
    switch_to "_releases/$site/$release"
    printf 'RELEASE=%s\nPREVIOUS=%s\nDEPLOYED_AT=%s\n' \
        "$release" "${prev##*/}" "$(date -u +%FT%TZ)" >"$state/release.env"
    # history lists releases oldest first. Keep the newest <keep> distinct ones,
    # and never the live or the previous release whatever the count.
    echo "$release" >>"$state/history"
    tac "$state/history" | awk '!seen[$0]++' | head -n "$keep" >"$state/history.keep"
    for entry in "$releases"/* "$releases"/.[!.]*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        name=$(basename "$entry")
        [[ "$name" == "$release" || "$name" == "${prev##*/}" ]] && continue
        # Anything that is not a kept release goes, symlinks and stray files included;
        # rm -rf removes a symlink itself, never what it points to.
        if ! real_release "$name" || ! grep -qxF "$name" "$state/history.keep"; then
            rm -rf "${releases:?}/${name:?}"
        fi
    done
    tac "$state/history.keep" >"$state/history"
    rm -f "$state/history.keep"
    ;;
rollback)
    previous=$(sed -n 's/^PREVIOUS=//p' "$state/release.env" 2>/dev/null || true)
    real_release "$previous" || fail "no previous release to roll back to"
    switch_to "_releases/$site/$previous"
    echo "::error::rolled back $site to $previous"
    ;;
*)
    echo "unknown mode $mode" >&2
    exit 2
    ;;
esac
