#!/usr/bin/env bash
# Tests for scripts/resolve.sh against the real upstream/ checkout. No daemon,
# GPU or checkpoint is needed.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
[[ -f $here/upstream/scripts/start.sh ]] || { echo "upstream/ is empty: git submodule update --init" >&2; exit 2; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/stack"
cp -r "$here/scripts" "$tmp/stack/"; ln -s "$here/upstream" "$tmp/stack/upstream"
export NEMO_HOME=$tmp/home MODEL_DIR=$tmp/model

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
check "image comes from upstream"         '[[ "$(cenv TF_IMAGE)" == vllm/vllm-omni:nightly-* ]]'
check "ports + served name resolved"      '[[ "$(cenv TF_PORT)" == 8000 && "$(cenv TF_HOST_PORT)" == 8893 && "$(cenv TF_SERVED_NAME)" == nemochonk-nano ]]'
check "weights are mounted read-only"     'grep -qF "\"$MODEL_DIR:/model:ro\"" "$gen/override.yml"'
check "variant E32 environment"           'grep -qF "\"VLLM_ML5_INT4_GROUP_SIZE=32\"" "$gen/override.yml"'
check "NEMO_HOME is not touched"          '[[ ! -e "$NEMO_HOME" ]]'
check "upstream's checkout stays clean"   '[[ -z "$(git -C "$here/upstream" status --short)" ]]'

run VARIANT=stock MAXSEQS=4; rc=$?
check "overrides reach the engine"        '(( rc == 0 )) && grep -qF "\"MAXSEQS=4\"" "$gen/override.yml" && ! grep -q VLLM_ML5 "$gen/override.yml"'

# upstream starting the server another way must fail loudly
cp -r "$here/upstream" "$tmp/up2"
sed -i 's/docker exec -d /docker run -d /' "$tmp/up2/scripts/start.sh"
rm "$tmp/stack/upstream"; ln -s "$tmp/up2" "$tmp/stack/upstream"
run; rc=$?
check "changed launch fails clearly"      '(( rc != 0 )) && grep -q "does not expect" "$tmp/out"'

echo; echo "$pass passed, $fail failed"
(( fail == 0 ))
