#!/usr/bin/env bash
# Exercises scripts/deploy-stacks.sh against a throwaway /opt tree and a local git
# repository standing in for GitHub, with a fake docker on PATH. Covers input
# validation, the main-only rule, the no-op adoption, install, validation failure,
# rollback, untouched files, the allow-list, the deploy lock, apps (compose file and
# deploy.env, brought up on their released tag) and the Cronicle sync step (against a stub sync committed to that repository). Touches nothing outside
# its temp dir.
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
deploy=$here/../deploy-stacks.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

opt=$work/opt
repo=$work/repo
bin=$work/bin
mkdir -p "$opt/stacks" "$opt/alpha" "$opt/beta" "$bin"
: >"$work/calls.log"
failures=0

cat >"$bin/docker" <<'FAKE'
#!/usr/bin/env bash
# Fake docker: the compose file content decides what the subcommands do.
set -Eeuo pipefail
[[ $1 == compose ]] || exit 2
file=""
for ((i = 2; i <= $#; i++)); do [[ ${!i} == -f ]] && { j=$((i + 1)); file=${!j}; }; done
case $* in
    *" config "*) ! grep -q INVALID "$file" ;;
    *" up "*) echo "up $(basename "$(dirname "$file")") $(head -1 "$file") ${IMAGE_TAG:-}" >>"$FAKE_STATE/calls.log"; ! grep -q BROKEN "$file" ;;
    *" ps "*) grep -q UNHEALTHY "$file" && echo container-id || true ;;
esac
FAKE
chmod +x "$bin/docker"

export DEPLOY_STACKS_OPT=$opt
export DEPLOY_STACKS_DOCKER=$bin/docker
export DEPLOY_STACKS_LOCK=$work/deploy.lock
export DEPLOY_STACKS_FETCH_RETRY_DELAY=0
export DEPLOY_STACKS_REPO=$repo
export DEPLOY_STACKS_CRONICLE_ENV=$work/cronicle-sync.env
export FAKE_STATE=$work
export PATH=$bin:$PATH

git init -q -b main "$repo"
git -C "$repo" config user.email test@example.invalid
git -C "$repo" config user.name test

# commit <stack> <first line of the compose file>; prints the commit sha
commit() {
    mkdir -p "$repo/stacks/$1"
    printf '%s\n' "$2" >"$repo/stacks/$1/docker-compose.yml"
    git -C "$repo" add -A
    git -C "$repo" commit -qm "$1 $2"
    git -C "$repo" rev-parse HEAD
}

run_deploy() { SSH_ORIGINAL_COMMAND=$1 "$deploy" >"$work/out.log" 2>&1; }

expect() {
    local name=$1 want=$2 input=$3 got=0
    run_deploy "$input" || got=1
    if [[ $got == "$want" ]]; then
        echo "ok   $name"
    else
        echo "FAIL $name"
        sed 's/^/     /' "$work/out.log"
        failures=$((failures + 1))
    fi
}

assert() {
    local name=$1
    shift
    if "$@"; then
        echo "ok   $name"
    else
        echo "FAIL $name"
        failures=$((failures + 1))
    fi
}

installed() { head -1 "$opt/$1/docker-compose.yml"; }
previous() { head -1 "$opt/stacks/previous/$1.yml"; }
up_count() { grep -c "^up $1" "$work/calls.log" || true; }
env_and_data_sum() { sha256sum "$opt/alpha/.env" "$opt/alpha/data.bin"; }

printf 'alpha\nbeta\n' >"$opt/stacks/allowed"
echo SECRET=1 >"$opt/alpha/.env"
echo data >"$opt/alpha/data.bin"
env_sum=$(sha256sum "$opt/alpha/.env" "$opt/alpha/data.bin")

sha1=$(commit alpha v1)
commit beta v1 >/dev/null
commit gamma v1 >/dev/null
sha_good=$(git -C "$repo" rev-parse HEAD)
cp "$repo/stacks/alpha/docker-compose.yml" "$opt/alpha/docker-compose.yml"
cp "$repo/stacks/beta/docker-compose.yml" "$opt/beta/docker-compose.yml"

expect "rejects an empty command" 1 ""
expect "rejects a short sha" 1 "abc123"
expect "rejects a command with extra words" 1 "$sha_good; id"
expect "rejects uppercase hex" 1 "${sha_good^^}"
if SSH_ORIGINAL_COMMAND=$sha_good "$deploy" extra >/dev/null 2>&1; then
    echo "FAIL rejects arguments"
    failures=$((failures + 1))
else
    echo "ok   rejects arguments"
fi

expect "adopts identical stacks without touching them" 0 "$sha_good"
assert "no compose up for identical stacks" test "$(up_count "")" = 0
assert "stack outside the allow-list is not created" test ! -e "$opt/gamma"

git -C "$repo" checkout -q -b side
sha_side=$(commit alpha side)
git -C "$repo" checkout -q main
expect "refuses a commit that is not on main" 1 "$sha_side"
assert "refused commit changes nothing" test "$(installed alpha)" = v1

sha_v2=$(commit alpha v2)
expect "deploys a changed stack" 0 "$sha_v2"
assert "installs the new compose file" test "$(installed alpha)" = v2
assert "brings the changed stack up once" test "$(up_count "alpha v2")" = 1
assert "keeps the previous file for rollback" test "$(previous alpha)" = v1
assert "leaves .env and data untouched" test "$(env_and_data_sum)" = "$env_sum"
assert "does not touch other stacks" test "$(installed beta)" = v1
assert "does not bring other stacks up" test "$(up_count beta)" = 0
assert "logs the deploy" grep -q "deployed alpha at $sha_v2" "$opt/stacks/deploy.log"

sha_invalid=$(commit alpha INVALID)
expect "refuses a compose file that does not validate" 1 "$sha_invalid"
assert "invalid file is never installed" test "$(installed alpha)" = v2

sha_broken=$(commit alpha BROKEN)
expect "fails when the stack does not come up" 1 "$sha_broken"
assert "restores the previous compose file" test "$(installed alpha)" = v2
assert "records the rollback" grep -q "ROLLBACK alpha: restored" "$opt/stacks/deploy.log"

sha_unhealthy=$(commit alpha UNHEALTHY)
expect "fails when a service is down after up" 1 "$sha_unhealthy"
assert "restores after an unhealthy stack" test "$(installed alpha)" = v2

expect "rolls back to an older commit on main" 0 "$sha1"
assert "older commit is installed" test "$(installed alpha)" = v1

mv "$opt/beta" "$work/beta.moved"
sha_beta=$(commit beta v2)
expect "refuses a stack whose host directory is missing" 1 "$sha_beta"
mv "$work/beta.moved" "$opt/beta"

exec 8>"$DEPLOY_STACKS_LOCK"
flock -n 8
expect "refuses while another deploy holds the lock" 1 "$sha_beta"
flock -u 8

echo "--- Cronicle sync step"
# commit_sync <version>: a stub sync that records how it was called; prints the sha
commit_sync() {
    mkdir -p "$repo/scripts" "$repo/jobs/events"
    echo '{"title":"stub"}' >"$repo/jobs/events/stub.json"
    cat >"$repo/scripts/sync-cronicle.sh" <<STUB
#!/usr/bin/env bash
printf '%s|%s|%s\n' "\$*" "\$CRONICLE_URL" "\${CRONICLE_API_KEY:+key}" >>"\$FAKE_STATE/sync.log"
echo "applied by stub $1"
[[ ! -e \$FAKE_STATE/sync-fails ]]
STUB
    chmod +x "$repo/scripts/sync-cronicle.sh"
    git -C "$repo" add -A
    git -C "$repo" commit -qm "sync $1"
    git -C "$repo" rev-parse HEAD
}
sync_calls() { grep -c . "$work/sync.log" || true; }
: >"$work/sync.log"

commit alpha v1 >/dev/null
sha_sync=$(commit_sync v1)
commit_sync v2 >/dev/null
expect "deploys without the Cronicle env file" 0 "$sha_sync"
assert "missing env file skips the sync" grep -q "cronicle sync skipped: no key" "$opt/stacks/deploy.log"
assert "missing env file never runs the sync" test "$(sync_calls)" = 0

printf "CRONICLE_API_KEY=''\nNOTIFY_EMAIL='ops@example.invalid'\n" >"$DEPLOY_STACKS_CRONICLE_ENV"
expect "deploys with an empty key" 0 "$sha_sync"
assert "empty key never runs the sync" test "$(sync_calls)" = 0

printf "CRONICLE_API_KEY='secret-key-1234'\nNOTIFY_EMAIL='ops@example.invalid'\nCRONICLE_URL='https://elsewhere.invalid'\n" >"$DEPLOY_STACKS_CRONICLE_ENV"
expect "deploys and syncs with a key" 0 "$sha_sync"
assert "runs the sync once" test "$(sync_calls)" = 1
assert "runs apply with fixed args, the local URL and the key" test "$(cat "$work/sync.log")" = "apply|http://127.0.0.1:3012|key"
assert "runs the sync of the deployed commit" grep -q "cronicle applied by stub v1" "$work/out.log"
assert "logs the sync" grep -q "cronicle applied by stub v1" "$opt/stacks/deploy.log"
assert "key never reaches the output" test "$(cat "$work/out.log" "$opt/stacks/deploy.log" | grep -c secret-key-1234)" = 0
assert "finishes after the sync" grep -q "done $sha_sync" "$opt/stacks/deploy.log"

touch "$work/sync-fails"
expect "a failed sync fails the run" 1 "$sha_sync"
assert "reports the failed sync" grep -q "FAILED $sha_sync: cronicle sync failed, the stacks are deployed" "$opt/stacks/deploy.log"
assert "keeps the deployed stacks" test "$(installed beta)" = v2
rm "$work/sync-fails"

: >"$work/sync.log"
expect "rolls back to a commit without jobs" 0 "$sha1"
assert "commit without jobs skips the sync" grep -q "cronicle sync skipped: no jobs at $sha1" "$opt/stacks/deploy.log"
assert "commit without jobs never runs the sync" test "$(sync_calls)" = 0

echo "--- apps"
# commit_app <first line of the compose file> <deploy.env line>; prints the sha
commit_app() {
    mkdir -p "$repo/apps/delta"
    printf '%s\n' "$1" >"$repo/apps/delta/docker-compose.yml"
    printf 'IMAGE=example\n%s\n' "$2" >"$repo/apps/delta/deploy.env"
    git -C "$repo" add -A
    git -C "$repo" commit -qm "delta $1 $2"
    git -C "$repo" rev-parse HEAD
}
mkdir -p "$opt/delta"
echo delta >>"$opt/stacks/allowed"

sha_a1=$(commit_app a1 KEEP_IMAGES=1)
expect "installs an app that was never released" 0 "$sha_a1"
assert "installs its compose file" test "$(installed delta)" = a1
assert "installs its deploy.env" grep -qx KEEP_IMAGES=1 "$opt/delta/deploy.env"
assert "does not start an app before its first release" test "$(up_count delta)" = 0

echo IMAGE_TAG=t1 >"$opt/delta/release.env"
sha_a2=$(commit_app a2 KEEP_IMAGES=1)
expect "updates a released app" 0 "$sha_a2"
assert "brings it up on its released image tag" grep -qx "up delta a2 t1" "$work/calls.log"

sha_a3=$(commit_app a2 KEEP_IMAGES=3)
expect "installs a deploy.env change" 0 "$sha_a3"
assert "replaces deploy.env" grep -qx KEEP_IMAGES=3 "$opt/delta/deploy.env"
assert "a deploy.env change alone restarts nothing" test "$(up_count "delta a2")" = 1

echo "--- jobs"
mkdir -p "$opt/epsilon" "$repo/apps/epsilon"
echo epsilon >>"$opt/stacks/allowed"
printf 'KIND=job\nIMAGE=example\n' >"$repo/apps/epsilon/deploy.env"
git -C "$repo" add -A
git -C "$repo" commit -qm "epsilon job"
sha_j1=$(git -C "$repo" rev-parse HEAD)
expect "installs a job's deploy.env" 0 "$sha_j1"
assert "the job's deploy.env is on the host" grep -qx KIND=job "$opt/epsilon/deploy.env"
assert "a job gets no compose file" test ! -e "$opt/epsilon/docker-compose.yml"

exit $((failures > 0))
