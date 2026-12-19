#!/usr/bin/env bash
# Tests for scripts/resolve.sh against the real upstream/ checkout, with a stub
# `docker` and a fake Hugging Face cache, so no daemon, GPU or checkpoint is
# needed. Run: ./test-resolve.sh
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
[[ -f $here/upstream/start.sh ]] || { echo "upstream/ is empty: git submodule update --init" >&2; exit 2; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/stack" "$tmp/hf/hub/models--Qwen--Qwen4-35B-A3B-FP8/snapshots/aaa" "$tmp/hf/hub/models--RadixArk--Qwen4-35B-A3B-Dflash2/snapshots/bbb"
echo '{}' > "$tmp/hf/hub/models--Qwen--Qwen4-35B-A3B-FP8/snapshots/aaa/config.json"
echo '{}' > "$tmp/hf/hub/models--Qwen--Qwen4-35B-A3B-FP8/snapshots/aaa/tokenizer.json"
echo '{}' > "$tmp/hf/hub/models--Qwen--Qwen4-35B-A3B-FP8/snapshots/aaa/chat_template.jinja"
echo '{}' > "$tmp/hf/hub/models--RadixArk--Qwen4-35B-A3B-Dflash2/snapshots/bbb/config.json"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/docker"; chmod +x "$tmp/bin/docker"
cp -r "$here/scripts" "$tmp/stack/"; ln -s "$here/upstream" "$tmp/stack/upstream"
export PATH="$tmp/bin:$PATH" HF_CACHE="$tmp/hf"

pass=0; fail=0
ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
run()  { ( cd "$tmp/stack" && env "$@" ./scripts/resolve.sh ) >"$tmp/out" 2>&1; }
cenv() { grep -E "^$1=" "$tmp/stack/.generated/compose.env" | head -1 | cut -d= -f2-; }

run; rc=$?
check "defaults: resolve succeeds"                   '(( rc == 0 ))'
check "image comes from upstream's config"           '[[ "$(cenv TF_IMAGE)" == tensorfold:source ]]'
check "serve command starts with serve <checkpoint>" "[[ \$(cenv TF_COMMAND) == \"'serve /huggingface/hub/models--Qwen--Qwen4-35B-A3B-FP8/snapshots/aaa \"* ]]"
check "defaults: --parallel 16, --context 524288"    '[[ "$(cenv TF_COMMAND)" == *"--parallel 16"* && "$(cenv TF_COMMAND)" == *"--context 524288"* ]]'
check "drafter snapshot is passed through"           '[[ "$(cenv TF_COMMAND)" == *"--drafter /huggingface/hub/models--RadixArk--Qwen4-35B-A3B-Dflash2/snapshots/bbb"* && "$(cenv TF_DRAFTER_DIR)" == "$HF_CACHE"/* ]]'
check "port + served name resolved"                  '[[ "$(cenv TF_PORT)" == 8888 && "$(cenv TF_SERVED_NAME)" == Qwen4-35B-FP8 ]]'
check "engine.env carries TF_FLASHNEXT_*"            'grep -q "^TF_FLASHNEXT_DRAFTS=6$" "$tmp/stack/.generated/engine.env"'
check "HF mount is the configured cache"             '[[ "$(cenv TF_HF_CACHE)" == "$HF_CACHE" ]]'
check "upstream's checkout stays clean (no .state)"  '[[ -z "$(git -C "$here/upstream" status --short)" ]]'

run PORT=8891 CONTEXT=1048576 PARALLEL=4 DFLASH=0 HOST_PORT=18891; rc=$?
check "overrides: resolve succeeds"                  '(( rc == 0 ))'
check "overrides reach the serve command"            '[[ "$(cenv TF_COMMAND)" == *"--port 8891"* && "$(cenv TF_COMMAND)" == *"--context 1048576"* && "$(cenv TF_COMMAND)" == *"--parallel 4"* ]]'
check "DFLASH=0 drops the drafter"                   '[[ "$(cenv TF_COMMAND)" != *--drafter* && -z "$(cenv TF_DRAFTER_DIR)" ]]'
check "PORT / HOST_PORT split"                       '[[ "$(cenv TF_PORT)" == 8891 && "$(cenv TF_HOST_PORT)" == 18891 ]]'
check "engine.env is not world-readable"             '[[ "$(stat -c %a "$tmp/stack/.generated/engine.env")" == 600 ]]'

# .env is read by upstream's rule (KEY=value, never executed)
printf 'PARALLEL=3\nCONTEXT=65536 # comment\n$(touch %s/pwned)\n' "$tmp" > "$tmp/stack/.env"
run; rc=$?
check ".env values apply, comments stripped"         '(( rc == 0 )) && [[ "$(cenv TF_COMMAND)" == *"--parallel 3"* && "$(cenv TF_COMMAND)" == *"--context 65536"* ]]'
check ".env is never executed"                       '[[ ! -e "$tmp/pwned" ]]'
rm -f "$tmp/stack/.env"

run MODEL_DIR="$tmp/elsewhere"; rc=$?
mkdir -p "$tmp/elsewhere"; echo '{}' > "$tmp/elsewhere/config.json"
run MODEL_DIR="$tmp/elsewhere"; rc=$?
check "a checkpoint outside the HF cache is refused" '(( rc != 0 )) && grep -q "unexpected mount" "$tmp/out"'

# upstream changing its dry-run output must fail loudly
cp -r "$here/upstream" "$tmp/up2" 2>/dev/null
sed -i "s/DRY_RUN: %q/PREVIEW: %q/" "$tmp/up2/start.sh"
rm "$tmp/stack/upstream"; ln -s "$tmp/up2" "$tmp/stack/upstream"
run; rc=$?
check "changed dry-run format fails with a clear message" '(( rc != 0 )) && grep -q "upstream changed its dry-run format" "$tmp/out"'

echo; echo "$pass passed, $fail failed"
(( fail == 0 ))
