#!/usr/bin/env bash
# Pre-flight for `make up`. Run after `make env`.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

die() { echo "check: $*" >&2; exit 1; }
ok()  { echo "check: ok: $*"; }
[[ -f .generated/compose.env ]] || die "run make env first"
set -a; . .generated/compose.env; set +a
MEM_CHECK=${MEM_CHECK:-$(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?MEM_CHECK=([01]).*/\2/p' .env 2>/dev/null | tail -1)}
MEM_CHECK=${MEM_CHECK:-1}

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon (is the rootless daemon running? systemctl --user status docker)"
docker network inspect sparky >/dev/null 2>&1 || die "network 'sparky' is missing: docker network create sparky"

docker image inspect "$TF_IMAGE" >/dev/null 2>&1 || die "image $TF_IMAGE is missing: make prepare"
ok "image $TF_IMAGE"
for f in params.json tekken.json consolidated-0000{1,2,3,4}-of-00004.safetensors; do
  [[ -f "$TF_MODEL_DIR/$f" ]] || die "no checkpoint at $TF_MODEL_DIR ($f is missing): make prepare"
done
ok "checkpoint $TF_MODEL_DIR"

# GPU memory is shared with every other eager engine; on the GB10 running out
# of unified memory can hang the host.
others=$(docker ps --filter name='^(qwen3\.8-flash-next|qwen4-35b-a3b|glm-5\.3-flash)$' --format '{{.Names}}' | paste -sd' ')
avail=$(awk '/^MemAvailable:/ { print int($2 / 1048576) }' /proc/meminfo)
need=95    # upstream: 81 GiB resident on the GPU, plus loading and the HTTP workers
problem=""
[[ -z "$others" ]] || problem="$others is running and shares the GPU memory (make down engine=<name> from the repo root)"
[[ -n "$problem" ]] || (( avail >= need )) || problem="$avail GiB of memory available, $need needed"
if [[ -z "$problem" ]]; then ok "$avail GiB available, no other engine running"
elif [[ "$MEM_CHECK" == 0 ]]; then echo "check: warning: $problem"
else die "$problem; MEM_CHECK=0 starts anyway"; fi
