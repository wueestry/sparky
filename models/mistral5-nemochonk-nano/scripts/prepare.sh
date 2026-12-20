#!/usr/bin/env bash
# Download the NVFP4 checkpoint and build the serving image with upstream's
# build.sh. Safe to re-run.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

MODEL_REPO=sojufx/NemoChonk-Nano-95B-A7B-Preview-NVFP4
MODEL_REV=5d2bd225d8166ca954b4a6f949d3394c51673505
sums=$PWD/scripts/weights.sha256
./scripts/resolve.sh
set -a; . .generated/compose.env; set +a

if [[ -f "$TF_MODEL_DIR/params.json" && ! -f "$TF_MODEL_DIR/verification.json" ]]; then
  echo "prepare: $TF_MODEL_DIR holds another checkpoint; point MODEL_DIR in .env somewhere else" >&2; exit 1
fi
verify() { (cd "$TF_MODEL_DIR" 2>/dev/null && sha256sum --quiet -c "$sums"); }
if [[ ! -f "$TF_MODEL_DIR/verification.json" ]] || ! verify; then
  command -v hf >/dev/null || { echo "prepare: the 'hf' CLI is needed to download the weights" >&2; exit 1; }
  hf download "$MODEL_REPO" --revision "$MODEL_REV" --local-dir "$TF_MODEL_DIR"
  verify
fi
echo "prepare: checkpoint verified at $TF_MODEL_DIR"

# build.sh clones the vLLM fork next to itself: give it a copy, so the submodule
# stays as checked out. The clone (engine/) is kept between builds.
if docker image inspect "$TF_IMAGE" >/dev/null 2>&1; then
  echo "prepare: image $TF_IMAGE is already built"
else
  build=.generated/build
  mkdir -p "$build"
  find "$build" -mindepth 1 -maxdepth 1 ! -name engine -exec rm -rf {} +
  tar -C upstream --exclude=./.git --exclude=./engine --exclude=./state -cf - . | tar -C "$build" -xf -
  TAG=$TF_IMAGE ./scripts/run-upstream.sh "$build/build.sh"
fi

# Only with Q2_HEAD=1: the 2-bit head screen, with the command start.sh would run.
if [[ -n "$TF_Q2_FILE" && ! -s "$TF_Q2_FILE" ]]; then
  mapfile -d '' -t q2 < .generated/docker-run.q2
  docker "${q2[@]}"
fi
