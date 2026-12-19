#!/usr/bin/env bash
# Tests for scripts/resolve.sh against the real upstream/ checkout, with a stub
# `docker` and fake weights, so no daemon, GPU or checkpoint is needed.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
[[ -f $here/upstream/start.sh ]] || { echo "upstream/ is empty: git submodule update --init" >&2; exit 2; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
data=$tmp/data
mkdir -p "$tmp/bin" "$tmp/stack" "$data/model" "$data/dflash2"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/docker"; chmod +x "$tmp/bin/docker"
cp -r "$here/scripts" "$tmp/stack/"; ln -s "$here/upstream" "$tmp/stack/upstream"
export PATH="$tmp/bin:$PATH" DATA_DIR="$data"
echo '{"model_type":"glm5_next","quantization_config":{"quant_method":"exl3","avg_bits":2.5}}' > "$data/model/config.json"
echo '{}' > "$data/model/tokenizer.json"
# the checkpoint's template carries the effort line upstream rewrites (VISION=0 reads this one)
sed -n 's/^base = "\(.*\)"$/\1/p' "$here/upstream/start.sh" > "$data/model/chat_template.jinja"; : > "$data/model/model.safetensors"
# the pinned revision, so upstream takes the fake weights as downloaded
( source "$here/upstream/scripts/config.sh" && printf '%s\n' "$MODEL_REVISION" ) > "$data/model/.revision"
echo '{}' > "$data/dflash2/config.json"; : > "$data/dflash2/model.safetensors"

pass=0; fail=0
ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
run()  { ( cd "$tmp/stack" && env "$@" ./scripts/resolve.sh ) >"$tmp/out" 2>&1; }
cenv() { grep -E "^$1=" "$tmp/stack/.generated/compose.env" | head -1 | cut -d= -f2-; }
gen=$tmp/stack/.generated

run PORT=8892; rc=$?
[[ $rc == 0 ]] || cat "$tmp/out"
check "resolve succeeds"                        '(( rc == 0 ))'
check "image comes from upstream's config"      '[[ "$(cenv TF_IMAGE)" == tensorfold-glm53-spark:* ]]'
check "serve command starts with serve /model"  "[[ \$(cenv TF_COMMAND) == \"'serve /model \"* ]]"
check "port + served name resolved"             '[[ "$(cenv TF_PORT)" == 8892 && "$(cenv TF_SERVED_NAME)" == GLM-5.3-Flash ]]'
check "weights are mounted read-only"           'grep -qF "\"$data/model:/model:ro\"" "$gen/mounts.yml"'
check "config.json overlay is written"          'grep -q "\"bits\": 4" "$gen/state/model-config.json"'
check "chat template is written"                'grep -q "reasoning_effort is not none" "$gen/state/chat_template.jinja"'
check "engine variables reach engine.env"       'grep -q "^TF_KV_SHARE=2$" "$gen/engine.env"'
check "engine.env is not world-readable"        '[[ "$(stat -c %a "$gen/engine.env")" == 600 ]]'
check "upstream's checkout stays clean"         '[[ -z "$(git -C "$here/upstream" status --short)" ]]'

run PORT=8892 CONTEXT=131072 DRAFTER=none VISION=0; rc=$?
check "overrides reach the serve command"       '(( rc == 0 )) && [[ "$(cenv TF_COMMAND)" == *"--context 131072"* && "$(cenv TF_COMMAND)" != *--vision* ]]'
check "DRAFTER=none drops the drafter mount"    '! grep -q /dflash2 "$gen/mounts.yml" && [[ -z "$(cenv TF_DRAFTER_DIR)" ]]'

# upstream changing its dry-run output must fail loudly
cp -r "$here/upstream" "$tmp/up2"
sed -i "s/log 'Here:'/log 'There:'/" "$tmp/up2/start.sh"
rm "$tmp/stack/upstream"; ln -s "$tmp/up2" "$tmp/stack/upstream"
run PORT=8892; rc=$?
check "changed dry-run format fails clearly"    '(( rc != 0 )) && grep -q "upstream changed its dry-run format" "$tmp/out"'

echo; echo "$pass passed, $fail failed"
(( fail == 0 ))
