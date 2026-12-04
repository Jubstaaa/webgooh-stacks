#!/usr/bin/env bash
# Installed as /usr/local/bin/cronicle-host-drift and run by Cronicle through the
# forced command of host_drift_key. Compares every file under host/ on main with the
# same path on this host, and the scripts listed in scripts/installed-copies.txt with
# their installed copies, and lists the files in the directories host/ manages that
# main does not have. It prints names only, never contents, and exits 1 on any
# difference so Cronicle reports a failure. Nothing is changed: a merged change to
# host/ is installed by hand, as the README describes.
set -Eeuo pipefail

REPO_URL=${REPO_URL:-https://github.com/Jubstaaa/webgooh-stacks}
ROOT=${ROOT:-}
MANAGED_DIRS=(/etc/infisical-agent/templates /opt/cronicle/conf/emails)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
git clone -q --depth 1 "$REPO_URL" "$work/repo"
main=$(git -C "$work/repo" rev-parse --short HEAD)

drift=0
compare() {
    local file=$1 path=$2
    if [[ ! -e $ROOT$path ]]; then
        echo "missing on the host: $path"
        drift=1
    elif ! cmp -s "$file" "$ROOT$path"; then
        echo "differs from main: $path"
        drift=1
    fi
}

while IFS= read -r -d '' file; do
    compare "$file" "${file#"$work/repo/host"}"
done < <(find "$work/repo/host" -type f -print0 | sort -z)

while read -r src dst; do
    [[ -z $src || $src == \#* ]] && continue
    if [[ $src == */ ]]; then
        for file in "$work/repo/$src"*; do
            [[ -f $file ]] && compare "$file" "$dst$(basename "$file")"
        done
    else
        compare "$work/repo/$src" "$dst"
    fi
done <"$work/repo/scripts/installed-copies.txt"

for dir in "${MANAGED_DIRS[@]}"; do
    [[ -d $ROOT$dir ]] || continue
    while IFS= read -r -d '' file; do
        path=${file#"$ROOT"}
        if [[ ! -e $work/repo/host$path ]]; then
            echo "not in main: $path"
            drift=1
        fi
    done < <(find "$ROOT$dir" -maxdepth 1 -type f -print0 | sort -z)
done

if ((drift)); then
    echo "the host differs from host/ at $main"
    exit 1
fi
echo "the host matches host/ at $main"
