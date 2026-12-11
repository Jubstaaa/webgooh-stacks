#!/usr/bin/env bash
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
policy=$here/../policy.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cd "$work"
git init -q .
mkdir -p stacks/demo
: >exceptions.txt
failures=0

good='{"image":"nginx:1.27@sha256:0000000000000000000000000000000000000000000000000000000000000001","restart":"unless-stopped","mem_limit":"128m","ports":[{"host_ip":"127.0.0.1","published":"8080"}]}'

run_policy() {
    jq -n --argjson svc "$1" '{services: {app: $svc}}' >model.json
    "$policy" stacks/demo model.json exceptions.txt >/dev/null 2>&1
}

expect() {
    local name=$1 want=$2 svc=$3 got=0
    run_policy "$svc" || got=1
    if [[ $got == "$want" ]]; then
        echo "ok   $name"
    else
        echo "FAIL $name"
        failures=$((failures + 1))
    fi
}

mutate() { jq -c "$1" <<<"$good"; }

expect "good service passes" 0 "$good"
expect "digest-only pin passes" 0 "$(mutate '.image = "nginx@sha256:0000000000000000000000000000000000000000000000000000000000000001"')"
expect "commit-SHA tag passes" 0 "$(mutate '.image = "ghcr.io/owner/app:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"')"
expect "tag without digest fails" 1 "$(mutate '.image = "nginx:1.27"')"
expect "short SHA tag fails" 1 "$(mutate '.image = "ghcr.io/owner/app:abc1234"')"
expect "untagged image fails" 1 "$(mutate '.image = "nginx"')"
expect "latest tag fails" 1 "$(mutate '.image = "nginx:latest"')"
expect "latest with a digest still fails" 1 "$(mutate '.image = "nginx:latest@sha256:0000000000000000000000000000000000000000000000000000000000000001"')"
expect "registry port is not a tag" 1 "$(mutate '.image = "localhost:5000/nginx"')"
expect "missing restart fails" 1 "$(mutate 'del(.restart)')"
expect "missing mem_limit fails" 1 "$(mutate 'del(.mem_limit)')"
expect "privileged fails" 1 "$(mutate '.privileged = true')"
expect "public port fails" 1 "$(mutate '.ports = [{"host_ip":"0.0.0.0","published":"80"}]')"
expect "unbound port fails" 1 "$(mutate '.ports = [{"published":"80"}]')"
expect "host network fails" 1 "$(mutate '.network_mode = "host"')"
expect "cap_add fails" 1 "$(mutate '.cap_add = ["NET_ADMIN"]')"
expect "host pid namespace fails" 1 "$(mutate '.pid = "host"')"
expect "host ipc namespace fails" 1 "$(mutate '.ipc = "host"')"
expect "docker.sock mount fails" 1 "$(mutate '.volumes = [{"type":"bind","source":"/var/run/docker.sock","target":"/s"}]')"

echo "network-host demo/app" >exceptions.txt
expect "excepted host network passes" 0 "$(mutate '.network_mode = "host"')"
echo "docker-sock demo/app" >exceptions.txt
expect "excepted docker.sock passes" 0 "$(mutate '.volumes = [{"type":"bind","source":"/var/run/docker.sock","target":"/s"}]')"
printf 'cap-add demo/app\npid-host demo/app\nipc-host demo/app\n' >exceptions.txt
expect "excepted cap_add and host namespaces pass" 0 "$(mutate '.cap_add = ["NET_ADMIN"] | .pid = "host" | .ipc = "host"')"
: >exceptions.txt

: >stacks/demo/.env
git add -f stacks/demo/.env
expect "committed .env fails" 1 "$good"

exit $((failures > 0))
