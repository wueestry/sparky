#!/usr/bin/env bash
# Pre-flight for `make up`: what start.sh checks before it launches, minus what
# is rootful-only. Run after `make env`.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

die() { echo "check: $*" >&2; exit 1; }
ok()  { echo "check: ok: $*"; }
[[ -f .generated/compose.env ]] || die "run make env first"
set -a; . .generated/compose.env; set +a

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon (is the rootless daemon running? systemctl --user status docker)"
if docker info -f '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless; then ok "rootless Docker"
else echo "check: note: this Docker daemon is not rootless; the stack works there too"; fi
docker network inspect sparky >/dev/null 2>&1 || die "network 'sparky' is missing: docker network create sparky"

docker image inspect "$TF_IMAGE" >/dev/null 2>&1 || die "image $TF_IMAGE is missing: make prepare"
ok "image $TF_IMAGE"
[[ -f "$TF_MODEL_DIR/config.json" ]] || die "checkpoint not found at $TF_MODEL_DIR: hf download \${MODEL_ID} (see .env.example)"
ok "checkpoint $TF_MODEL_DIR"
if [[ -n "${TF_DRAFTER_DIR:-}" ]]; then
  [[ -f "$TF_DRAFTER_DIR/config.json" ]] || die "DFlash2 drafter not found at $TF_DRAFTER_DIR: hf download \${DFLASH_MODEL}"
  ok "drafter $TF_DRAFTER_DIR"
fi

# The engine rejects bad arguments before it touches the model path
# ("neither a directory"), so run it offline against a dummy path.
read -ra c <<<"$TF_COMMAND"
c[1]=/nonexistent/argument-check
code=0
docker run --rm --network none --entrypoint /opt/tensorfold/native/bin/tensorfold-native "$TF_IMAGE" \
  "${c[@]}" >/dev/null 2>.generated/args.err || code=$?
if (( code == 2 )) || ! grep -q 'neither a directory' .generated/args.err; then
  cat .generated/args.err >&2
  die "tensorfold-native serve rejects these arguments"
fi
ok "serve arguments accepted"

# GPU memory is shared with every other eager engine; on the GB10 running out
# of unified memory can hang the host.
others=$(docker ps --filter name='^(qwen3\.8-flash-next|glm-5\.3-flash|mistral5-nemochonk-nano)$' --format '{{.Names}}')
if [[ -n "$others" ]]; then
  [[ "${MEM_CHECK:-1}" == 0 ]] && echo "check: warning: $others is running and shares the GPU memory" ||
    die "$others is running and shares the GPU memory (MEM_CHECK=0 starts anyway; make down engine=$others from the repo root)"
else
  ok "no other GPU engine running"
fi
