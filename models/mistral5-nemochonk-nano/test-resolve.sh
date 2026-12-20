#!/usr/bin/env bash
# Tests for scripts/resolve.sh against the real upstream/ checkout. No daemon,
# GPU or checkpoint is needed.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
[[ -f $here/upstream/start.sh ]] || { echo "upstream/ is empty: git submodule update --init" >&2; exit 2; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/stack"
cp -r "$here/scripts" "$tmp/stack/"; ln -s "$here/upstream" "$tmp/stack/upstream"
export MODEL_DIR=$tmp/model

pass=0; fail=0
ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
run()  { ( cd "$tmp/stack" && env "$@" ./scripts/resolve.sh ) >"$tmp/out" 2>&1; }
cenv() { grep -E "^$1=" "$tmp/stack/.generated/compose.env" | head -1 | cut -d= -f2-; }
gen=$tmp/stack/.generated

run; rc=$?
[[ $rc == 0 ]] || cat "$tmp/out"
check "resolve succeeds"                  '(( rc == 0 ))'
check "image tagged by build inputs"      '[[ "$(cenv TF_IMAGE)" =~ ^nemochonk-spark:[0-9a-f]{12}$ ]]'
check "ports + served name resolved"      '[[ "$(cenv TF_PORT)" == 8000 && "$(cenv TF_HOST_PORT)" == 8893 && "$(cenv TF_SERVED_NAME)" == nemochonk ]]'
check "weights are mounted read-only"     'grep -qF "\"$MODEL_DIR:/model:ro\"" "$gen/override.yml"'
check "NVFP4 trunk, MTP 1"                'grep -qF "\"NEMO_TRUNK=nvfp4\"" "$gen/override.yml" && grep -qF "num_speculative_tokens\\\":1" "$gen/override.yml"'
check "no 2-bit head screen by default"   '[[ -z "$(cenv TF_Q2_FILE)" && ! -e "$gen/docker-run.q2" ]] && ! grep -q NEMO_Q2_HEAD "$gen/override.yml"'
check "upstream's checkout stays clean"   '[[ -z "$(git -C "$here/upstream" status --short --ignored)" ]]'

run Q2_HEAD=1; rc=$?
check "Q2_HEAD=1 mounts the head screen"  '(( rc == 0 )) && [[ "$(cenv TF_Q2_FILE)" == "$gen"/state/*.pt && -s "$gen/docker-run.q2" ]]'

run TRUNK=mixed SEQS=8 TOPK=full HOST_PORT=9000; rc=$?
check "overrides reach the engine"        '(( rc == 0 )) && grep -qF "fp4-modules-mixed.json:" "$gen/override.yml" && grep -qF "\"--max-num-seqs\", \"8\"" "$gen/override.yml" && ! grep -q ADAPTIVE_TOPK "$gen/override.yml" && [[ "$(cenv TF_HOST_PORT)" == 9000 ]]'

echo 'VARIANT=E32' > "$tmp/stack/.env"
run; rc=$?
check "previous recipe's .env is refused" '(( rc != 0 )) && grep -q "previous recipe (VARIANT)" "$tmp/out"'
rm "$tmp/stack/.env"

# upstream starting the server another way must fail loudly
cp -r "$here/upstream" "$tmp/up2"
rm "$tmp/stack/upstream"; ln -s "$tmp/up2" "$tmp/stack/upstream"
sed -i 's/docker run -d /docker create /' "$tmp/up2/start.sh"
run; rc=$?
check "changed launch fails clearly"      '(( rc != 0 )) && grep -q "does not expect" "$tmp/out"'
sed -i 's/docker create /docker run -d --privileged true /' "$tmp/up2/start.sh"
run; rc=$?
check "new docker option fails clearly"   '(( rc != 0 )) && grep -q "new option: --privileged" "$tmp/out"'

echo; echo "$pass passed, $fail failed"
(( fail == 0 ))
