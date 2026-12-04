#!/usr/bin/env bash
# Forced command behind the webgooh-stacks deploy key. Lives on the host as
# /usr/local/bin/deploy-stacks and is bound to that key in authorized_keys:
#   restrict,command="/usr/local/bin/deploy-stacks" ssh-ed25519 <key> ...
# sshd runs it with no arguments and puts what the caller typed in
# SSH_ORIGINAL_COMMAND; the only accepted input is a 40-hex commit sha.
#
# The script fetches that commit from the fixed repository URL itself and requires
# it to be on main. For every name in the host allow-list (STACKS/allowed) whose
# compose file (stacks/<name>/ or apps/<name>/) differs from
# /opt/<name>/docker-compose.yml it validates the new file, installs it, runs
# `docker compose up -d --wait` and checks that no service is down. A failure
# restores that name's previous compose file and exits 1. For an app it also installs
# apps/<name>/deploy.env, the settings deploy-app reads, and brings the compose file
# up on the image tag recorded in /opt/<name>/release.env; an app that was never
# released only gets its files, its first release starts it. It never touches .env,
# volumes, other files or names outside the list. An app with only deploy.env is a
# scheduled job: only that file is installed.
#
# After the stacks it runs scripts/sync-cronicle.sh apply from that same commit against
# the local Cronicle, with the key from a root-only env file rendered by
# infisical-agent. Mode, URL and arguments are fixed here; without a key the step is
# skipped. A failed sync is logged and exits 1, the stacks stay deployed.
set -Eeuo pipefail
umask 022

OPT=${DEPLOY_STACKS_OPT:-/opt}
STATE=${DEPLOY_STACKS_STATE:-$OPT/stacks}
REPO_URL=${DEPLOY_STACKS_REPO:-https://github.com/Jubstaaa/webgooh-stacks.git}
DOCKER=${DEPLOY_STACKS_DOCKER:-docker}
LOCK=${DEPLOY_STACKS_LOCK:-/run/deploy-stacks.lock}
WAIT_TIMEOUT=${DEPLOY_STACKS_WAIT_TIMEOUT:-180}
FETCH_RETRY_DELAY=${DEPLOY_STACKS_FETCH_RETRY_DELAY:-5}
SYNC_ENV=${DEPLOY_STACKS_CRONICLE_ENV:-/etc/webgooh-stacks/cronicle-sync.env}
CRONICLE_LOCAL_URL=http://127.0.0.1:3012
ALLOWED=$STATE/allowed
PREVIOUS=$STATE/previous
LOG=$STATE/deploy.log

sha=""
work=""

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG" >&2; }
die() { log "FAILED ${sha:-input}: $*"; exit 1; }

# An app's compose file requires IMAGE_TAG and has no fallback, so every call gets the
# released tag. Before an app's first release there is none: the placeholder only lets
# `config` and `ps` resolve the file, and deploy_stack never starts an app without one.
UNRELEASED_TAG=0000000000000000000000000000000000000000

compose() {
    local stack=$1 file=$2 tag
    shift 2
    tag=$(release_tag "$stack")
    IMAGE_TAG=${tag:-$UNRELEASED_TAG} "$DOCKER" compose --project-directory "$OPT/$stack" -p "$stack" -f "$file" "$@"
}

require_sha() {
    [[ $# -eq 0 ]] || die "the forced command takes no arguments"
    [[ ${SSH_ORIGINAL_COMMAND:-} =~ ^[0-9a-f]{40}$ ]] || die "expected a 40-hex commit sha"
    sha=$SSH_ORIGINAL_COMMAND
}

fetch_release() {
    work=$(mktemp -d)
    git init -q "$work"
    export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
    # GitHub resets the droplet's connection now and then; a fetch is safe to repeat.
    local attempt
    for attempt in 1 2 3; do
        git -C "$work" fetch -q --no-tags "$REPO_URL" main:refs/heads/main && break
        ((attempt < 3)) || die "cannot fetch main"
        sleep "$FETCH_RETRY_DELAY"
    done
    git -C "$work" merge-base --is-ancestor "$sha" main 2>/dev/null || die "$sha is not on main"
}

stack_is_healthy() {
    [[ -z $(compose "$1" "$OPT/$1/docker-compose.yml" ps --status exited --status restarting --status dead -q) ]]
}

# The image tag an app runs, from the release deploy-app recorded; empty for a stack.
release_tag() {
    [[ ! -f $OPT/$1/release.env ]] || sed -n 's/^IMAGE_TAG=//p' "$OPT/$1/release.env"
}

bring_up() {
    compose "$1" "$OPT/$1/docker-compose.yml" up -d --wait --wait-timeout "$WAIT_TIMEOUT" >&2
}

# Prints "stacks" or "apps", whichever directory defines <name> at the release, or
# "jobs" for an app with a deploy.env and no compose file (a scheduled job).
kind_of() {
    local kind
    for kind in stacks apps; do
        if at_release "$kind/$1/docker-compose.yml"; then
            echo "$kind"
            return 0
        fi
    done
    if at_release "apps/$1/deploy.env"; then
        echo jobs
        return 0
    fi
    return 1
}

install_deploy_env() {
    local app=$1 candidate=$work/$1.deploy.env
    git -C "$work" show "$sha:apps/$app/deploy.env" >"$candidate" 2>/dev/null || die "$app: apps/$app/deploy.env is missing"
    cmp -s "$candidate" "$OPT/$app/deploy.env" && return 0
    install -m 0644 "$candidate" "$OPT/$app/deploy.env"
    log "installed $app/deploy.env"
}

restore_previous() {
    local stack=$1
    if [[ ! -f $PREVIOUS/$stack.yml ]]; then
        log "ROLLBACK $stack: no previous compose file, left as installed"
        return
    fi
    install -m 0644 "$PREVIOUS/$stack.yml" "$OPT/$stack/docker-compose.yml"
    bring_up "$stack" || log "ROLLBACK $stack: previous compose did not come up either"
    log "ROLLBACK $stack: restored the previous compose file"
}

deploy_stack() {
    local stack=$1 dir=$OPT/$1 candidate=$work/$1.yml kind
    if ! kind=$(kind_of "$stack"); then
        log "skip $stack: no definition at $sha"
        return 0
    fi
    [[ -d $dir ]] || die "$dir does not exist; create the stack directory on the host first"
    if [[ $kind == jobs ]]; then
        install_deploy_env "$stack"
        log "unchanged $stack (a job: deploy.env only)"
        return 0
    fi
    git -C "$work" show "$sha:$kind/$stack/docker-compose.yml" >"$candidate"
    [[ $kind == stacks ]] || install_deploy_env "$stack"
    if cmp -s "$candidate" "$dir/docker-compose.yml"; then
        log "unchanged $stack"
        return 0
    fi
    compose "$stack" "$candidate" config -q >&2 || die "$stack: compose file does not validate, nothing changed"
    if [[ -f $dir/docker-compose.yml ]]; then
        install -m 0600 "$dir/docker-compose.yml" "$PREVIOUS/$stack.yml"
    fi
    install -m 0644 "$candidate" "$dir/docker-compose.yml"
    if [[ $kind == apps && -z $(release_tag "$stack") ]]; then
        log "installed $stack at $sha; its first release starts it"
        return 0
    fi
    if bring_up "$stack" && stack_is_healthy "$stack"; then
        log "deployed $stack at $sha"
        return 0
    fi
    restore_previous "$stack"
    die "$stack: did not come up healthy"
}

run_cronicle_sync() (
    unset CRONICLE_API_KEY NOTIFY_EMAIL
    # shellcheck source=/dev/null
    [[ ! -f $SYNC_ENV ]] || . "$SYNC_ENV"
    if [[ -z ${CRONICLE_API_KEY:-} ]]; then
        echo "sync skipped: no key"
        exit 0
    fi
    export CRONICLE_API_KEY NOTIFY_EMAIL
    CRONICLE_URL=$CRONICLE_LOCAL_URL exec "$work/release/scripts/sync-cronicle.sh" apply
)

at_release() { git -C "$work" cat-file -e "$sha:$1" 2>/dev/null; }

sync_cronicle() {
    if ! at_release jobs/events || ! at_release scripts/sync-cronicle.sh; then
        log "cronicle sync skipped: no jobs at $sha"
        return 0
    fi
    mkdir "$work/release"
    git -C "$work" archive "$sha" jobs scripts/sync-cronicle.sh | tar -x -C "$work/release"
    run_cronicle_sync 2>&1 | while IFS= read -r line; do log "cronicle $line"; done
}

main() {
    local stack
    local -a stacks
    mkdir -p "$PREVIOUS"
    require_sha "$@"
    exec 9>"$LOCK"
    flock -n 9 || die "another deploy holds $LOCK"
    [[ -f $ALLOWED ]] || die "$ALLOWED is missing"
    mapfile -t stacks <"$ALLOWED"
    fetch_release
    trap 'rm -rf "$work"' EXIT
    for stack in "${stacks[@]}"; do
        [[ -z $stack ]] && continue
        [[ $stack =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "invalid stack name in $ALLOWED"
        deploy_stack "$stack"
    done
    sync_cronicle || die "cronicle sync failed, the stacks are deployed"
    log "done $sha"
}

exec </dev/null
main "$@"
