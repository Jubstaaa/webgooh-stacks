#!/usr/bin/env bash
# Runs jobs/scripts/host-drift.sh against a local repository and a fake root.
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
drift=$here/../../jobs/scripts/host-drift.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

repo=$work/repo
mkdir -p "$repo/host/etc/infisical-agent/templates" "$repo/host/etc/app"
echo a >"$repo/host/etc/app/a.conf"
echo t >"$repo/host/etc/infisical-agent/templates/t.tpl"
mkdir -p "$repo/scripts/lib" "$repo/jobs/scripts"
echo deploy >"$repo/scripts/deploy.sh"
echo lib >"$repo/scripts/lib/one.sh"
printf '%s\n' '# comment' 'scripts/deploy.sh /usr/local/bin/deploy' 'scripts/lib/ /usr/local/lib/stacks/' >"$repo/scripts/installed-copies.txt"
git -C "$repo" init -q
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -qm init

root=$work/root
reset_root() {
    rm -rf "$root"
    cp -R "$repo/host" "$root"
    mkdir -p "$root/usr/local/bin" "$root/usr/local/lib/stacks"
    cp "$repo/scripts/deploy.sh" "$root/usr/local/bin/deploy"
    cp "$repo/scripts/lib/one.sh" "$root/usr/local/lib/stacks/one.sh"
}

expect() {
    local name=$1 want=$2 got=0
    REPO_URL=file://$repo ROOT=$root "$drift" >"$work/out" 2>&1 || got=$?
    if [[ $got == "$want" ]]; then
        echo "ok   $name"
    else
        echo "FAIL $name (exit $got)"
        cat "$work/out"
        failures=$((failures + 1))
    fi
}

reset_root
expect "a matching host passes" 0

echo changed >"$root/etc/app/a.conf"
expect "a changed file fails" 1
grep -q "differs from main: /etc/app/a.conf" "$work/out" || { echo "FAIL names the changed file"; failures=$((failures + 1)); }
grep -q changed "$work/out" && { echo "FAIL printed file contents"; failures=$((failures + 1)); }

reset_root
rm "$root/etc/app/a.conf"
expect "a missing file fails" 1

reset_root
echo extra >"$root/etc/infisical-agent/templates/extra.tpl"
expect "an extra file in a managed directory fails" 1
grep -q "not in main: /etc/infisical-agent/templates/extra.tpl" "$work/out" || { echo "FAIL names the extra file"; failures=$((failures + 1)); }

reset_root
echo stale >"$root/usr/local/bin/deploy"
expect "a stale installed script fails" 1
grep -q "differs from main: /usr/local/bin/deploy" "$work/out" || { echo "FAIL names the stale script"; failures=$((failures + 1)); }

reset_root
rm "$root/usr/local/lib/stacks/one.sh"
expect "a missing installed library file fails" 1

exit $((failures > 0))
