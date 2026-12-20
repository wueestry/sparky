#!/usr/bin/env bash
# Download the checkpoint, then run upstream's install.sh (the vLLM fork, its
# patches and a venv in NEMO_HOME). Safe to re-run.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

MODEL_REPO=mistralai/NemoChonk-Nano-95B-A7B-Preview
./scripts/resolve.sh
set -a; . .generated/compose.env; set +a

if ! (cd "$TF_MODEL_DIR" 2>/dev/null && sha256sum --quiet -c "$OLDPWD/upstream/scripts/weights.sha256"); then
  command -v hf >/dev/null || { echo "prepare: the 'hf' CLI is needed to download the weights" >&2; exit 1; }
  hf download "$MODEL_REPO" --local-dir "$TF_MODEL_DIR"
  (cd "$TF_MODEL_DIR" && sha256sum -c "$OLDPWD/upstream/scripts/weights.sha256")
fi
echo "prepare: checkpoint verified at $TF_MODEL_DIR"

# install.sh works in a container of its own; it is removed afterwards.
export CONTAINER=mistral5-nemochonk-nano-install
trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1 || true' EXIT
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
./scripts/run-upstream.sh upstream/scripts/install.sh
