#!/usr/bin/env bash
# Stack policy on the resolved compose model of one stack.
#   policy.sh <stack-dir> <resolved-config.json> <exceptions-file>
# The exceptions file lists "<rule> <stack>/<service>" lines; rules are docker-sock
# and network-host.
set -Eeuo pipefail

stack_dir=$1
config=$2
exceptions=$3
stack=$(basename "$stack_dir")
violations=0

fail() {
    echo "::error::$stack: $*"
    violations=1
}

excepted() { grep -qxF "$1 $stack/$2" "$exceptions"; }

list() { jq -r "$1" "$config"; }

for service in $(list '.services | keys[]'); do
    svc=".services[\"$service\"]"

    image=$(list "$svc.image // \"\"")
    if [[ -z $image ]] || [[ $image != *@sha256:* && ${image##*/} != *:* ]] || [[ ${image%%@*} == *:latest ]]; then
        fail "$service: image '$image' must be pinned by an explicit tag other than latest"
    fi

    [[ $(list "$svc.restart // \"\"") != "" ]] || fail "$service: restart policy is missing"
    [[ $(list "$svc.mem_limit // $svc.deploy.resources.limits.memory // \"\"") != "" ]] || fail "$service: mem_limit is missing"
    [[ $(list "$svc.privileged // false") == false ]] || fail "$service: privileged is not allowed"

    open_ports=$(list "[$svc.ports[]? | select(.host_ip != \"127.0.0.1\") | .published] | join(\",\")")
    [[ -z $open_ports ]] || fail "$service: ports not bound to 127.0.0.1: $open_ports"

    if [[ $(list "$svc.network_mode // \"\"") == host ]] && ! excepted network-host "$service"; then
        fail "$service: network_mode host needs an entry in the exceptions file"
    fi

    socket_mounts=$(list "[$svc.volumes[]? | select(.type == \"bind\") | select(.source | test(\"docker\\\\.sock\$\"))] | length")
    if (( socket_mounts > 0 )) && ! excepted docker-sock "$service"; then
        fail "$service: docker.sock mount needs an entry in the exceptions file"
    fi
done

committed=$(git ls-files -- "$stack_dir" | grep -E '(^|/)\.env$|\.(pem|key)$' || true)
[[ -z $committed ]] || fail "secret-bearing files are committed: $committed"

if (( violations )); then
    exit 1
fi
echo "policy ok: $stack"
