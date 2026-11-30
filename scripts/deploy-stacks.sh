#!/usr/bin/env bash
# Forced command behind the webgooh-stacks deploy key. Lives on the host as
# /usr/local/bin/deploy-stacks and is bound to that key in authorized_keys:
#   restrict,command="/usr/local/bin/deploy-stacks" ssh-ed25519 <key> ...
# sshd runs it with no arguments and puts what the caller typed in
# SSH_ORIGINAL_COMMAND; the only accepted input is a 40-hex commit sha.
#
# The script fetches that commit from the fixed repository URL itself and requires
# it to be on main. For every stack named in the host allow-list (STACKS/allowed)
# whose compose file differs from /opt/<stack>/docker-compose.yml it validates the
# new file, installs it, runs `docker compose up -d --wait` and checks that no
# service is down. A failure restores that stack's previous compose file and exits 1.
# It never touches .env, volumes, other files of a stack or stacks outside the list.
set -Eeuo pipefail
umask 022

OPT=${DEPLOY_STACKS_OPT:-/opt}
STATE=${DEPLOY_STACKS_STATE:-$OPT/stacks}
REPO_URL=${DEPLOY_STACKS_REPO:-https://github.com/Jubstaaa/webgooh-stacks.git}
DOCKER=${DEPLOY_STACKS_DOCKER:-docker}
LOCK=${DEPLOY_STACKS_LOCK:-/run/deploy-stacks.lock}
WAIT_TIMEOUT=${DEPLOY_STACKS_WAIT_TIMEOUT:-180}
ALLOWED=$STATE/allowed
PREVIOUS=$STATE/previous
LOG=$STATE/deploy.log

sha=""
work=""

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG" >&2; }
die() { log "FAILED ${sha:-input}: $*"; exit 1; }

compose() {
    local stack=$1 file=$2
    shift 2
    "$DOCKER" compose --project-directory "$OPT/$stack" -p "$stack" -f "$file" "$@"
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
    git -C "$work" fetch -q --no-tags "$REPO_URL" main:refs/heads/main || die "cannot fetch main"
    git -C "$work" merge-base --is-ancestor "$sha" main 2>/dev/null || die "$sha is not on main"
}

stack_is_healthy() {
    [[ -z $(compose "$1" "$OPT/$1/docker-compose.yml" ps --status exited --status restarting --status dead -q) ]]
}

bring_up() {
    compose "$1" "$OPT/$1/docker-compose.yml" up -d --wait --wait-timeout "$WAIT_TIMEOUT" >&2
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
    local stack=$1 dir=$OPT/$1 candidate=$work/$1.yml
    if ! git -C "$work" show "$sha:stacks/$stack/docker-compose.yml" >"$candidate" 2>/dev/null; then
        log "skip $stack: no definition at $sha"
        return 0
    fi
    [[ -d $dir ]] || die "$dir does not exist; create the stack directory on the host first"
    if cmp -s "$candidate" "$dir/docker-compose.yml"; then
        log "unchanged $stack"
        return 0
    fi
    compose "$stack" "$candidate" config -q >&2 || die "$stack: compose file does not validate, nothing changed"
    if [[ -f $dir/docker-compose.yml ]]; then
        install -m 0600 "$dir/docker-compose.yml" "$PREVIOUS/$stack.yml"
    fi
    install -m 0644 "$candidate" "$dir/docker-compose.yml"
    if bring_up "$stack" && stack_is_healthy "$stack"; then
        log "deployed $stack at $sha"
        return 0
    fi
    restore_previous "$stack"
    die "$stack: did not come up healthy"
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
    log "done $sha"
}

exec </dev/null
main "$@"
