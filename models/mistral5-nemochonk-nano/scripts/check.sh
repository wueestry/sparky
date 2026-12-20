#!/usr/bin/env bash
# Pre-flight for `make up`. Run after `make env`.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

die() { echo "check: $*" >&2; exit 1; }
ok()  { echo "check: ok: $*"; }
[[ -f .generated/compose.env ]] || die "run make env first"
set -a; . .generated/compose.env; set +a
MEM_CHECK=$(./scripts/run-upstream.sh bash -c 'echo "${MEM_CHECK:-1}"')

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon (is the rootless daemon running? systemctl --user status docker)"
docker network inspect sparky >/dev/null 2>&1 || die "network 'sparky' is missing: docker network create sparky"

docker image inspect "$TF_IMAGE" >/dev/null 2>&1 || die "image $TF_IMAGE is missing: make prepare"
ok "image $TF_IMAGE"
# verification.json comes with the NVFP4 repack only, not with Mistral's own checkpoint.
[[ -f "$TF_MODEL_DIR/params.json" && -f "$TF_MODEL_DIR/verification.json" ]] || die "no NVFP4 checkpoint at $TF_MODEL_DIR: make prepare"
ok "checkpoint $TF_MODEL_DIR"
[[ -z "$TF_Q2_FILE" || -s "$TF_Q2_FILE" ]] || die "Q2_HEAD=1 needs $TF_Q2_FILE: make prepare"

# GPU memory is shared with every other eager engine; on the GB10 running out
# of unified memory can hang the host.
others=$(docker ps --filter name='^(qwen3\.8-flash-next|qwen4-35b-a3b|glm-5\.3-flash)$' --format '{{.Names}}' | paste -sd' ')
avail=$(awk '/^MemAvailable:/ { print int($2 / 1048576) }' /proc/meminfo)
need=106   # MEMORY=0.80 of 121 GiB, plus the host side of the engine
problem=""
[[ -z "$others" ]] || problem="$others is running and shares the GPU memory (make down engine=<name> from the repo root)"
[[ -n "$problem" ]] || (( avail >= need )) || problem="$avail GiB of memory available, $need needed"
if [[ -z "$problem" ]]; then ok "$avail GiB available, no other engine running"
elif [[ "$MEM_CHECK" == 0 ]]; then echo "check: warning: $problem"
else die "$problem; MEM_CHECK=0 starts anyway"; fi
