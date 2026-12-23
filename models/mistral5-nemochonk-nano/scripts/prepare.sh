#!/usr/bin/env bash
# Download the checkpoint (upstream's download_model.sh) and build the serving
# image (upstream's docker/Dockerfile). Safe to re-run.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

./scripts/resolve.sh
set -a; . .generated/compose.env; set +a

complete() {
  local f
  for f in params.json tekken.json consolidated-0000{1,2,3,4}-of-00004.safetensors; do
    [[ -f "$TF_MODEL_DIR/$f" ]] || return 1
  done
}
if complete; then
  echo "prepare: checkpoint present at $TF_MODEL_DIR"
else
  HF_REPO_ID=$TF_MODEL_REPO upstream/scripts/download_model.sh "$TF_MODEL_DIR"
  complete || { echo "prepare: the checkpoint at $TF_MODEL_DIR is incomplete" >&2; exit 1; }
fi

if docker image inspect "$TF_IMAGE" >/dev/null 2>&1; then
  echo "prepare: image $TF_IMAGE is already built"
else
  docker build -f upstream/docker/Dockerfile --build-arg TARGET=spark \
    --build-arg MAKE_JOBS="${MAKE_JOBS:-8}" -t "$TF_IMAGE" upstream
fi
