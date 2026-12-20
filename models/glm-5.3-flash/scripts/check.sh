#!/usr/bin/env bash
# Pre-flight for `make up`: what start.sh checks before it launches, minus what
# only a host-network, two-Spark start needs. Run after `make env`.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

die() { echo "check: $*" >&2; exit 1; }
ok()  { echo "check: ok: $*"; }
[[ -f .generated/compose.env ]] || die "run make env first"
set -a; . .generated/compose.env; set +a

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon (is the rootless daemon running? systemctl --user status docker)"
docker network inspect sparky >/dev/null 2>&1 || die "network 'sparky' is missing: docker network create sparky"

docker image inspect "$TF_IMAGE" >/dev/null 2>&1 || die "image $TF_IMAGE is missing: make prepare"
ok "image $TF_IMAGE"
[[ -f "$TF_MODEL_DIR/config.json" ]] || die "checkpoint not found at $TF_MODEL_DIR: make prepare"
ok "checkpoint $TF_MODEL_DIR"
if [[ -n "${TF_DRAFTER_DIR:-}" ]]; then
  [[ -f "$TF_DRAFTER_DIR/config.json" ]] || die "DFlash2 drafter not found at $TF_DRAFTER_DIR: make prepare"
  ok "drafter $TF_DRAFTER_DIR"
fi
# Docker would create a missing mount source as an empty directory.
while read -r src; do
  [[ -e "$src" ]] || die "mount source $src is missing: make prepare"
done < <(sed -n 's/^      - "\([^:]*\):.*/\1/p' .generated/mounts.yml)

read -ra c <<<"$TF_COMMAND"
c[1]=/nonexistent/argument-check
code=0
docker run --rm --network none --entrypoint "$TF_ENTRYPOINT" "$TF_IMAGE" \
  "${c[@]}" >/dev/null 2>.generated/args.err || code=$?
if (( code == 2 )) || ! grep -q 'neither a directory' .generated/args.err; then
  cat .generated/args.err >&2
  die "tensorfold-native serve rejects these arguments"
fi
ok "serve arguments accepted"

# GPU memory is shared with every other eager engine; on the GB10 running out
# of unified memory can hang the host.
others=$(docker ps --filter name='^(qwen3\.8-flash-next|qwen4-35b-a3b|mistral5-nemochonk-nano)$' --format '{{.Names}}' | paste -sd' ')
avail=$(awk '/^MemAvailable:/ { print int($2 / 1048576) }' /proc/meminfo)
problem=""
[[ -z "$others" ]] || problem="$others is running and shares the GPU memory (make down engine=<name> from the repo root)"
[[ -n "$problem" ]] || (( avail >= TF_MIN_AVAIL_GIB )) || problem="$avail GiB of memory available, $TF_MIN_AVAIL_GIB needed"
if [[ -z "$problem" ]]; then ok "$avail GiB available, no other engine running"
elif [[ "${MEM_CHECK:-1}" == 0 ]]; then echo "check: warning: $problem"
else die "$problem; MEM_CHECK=0 starts anyway"; fi
