#!/usr/bin/env bash
# Tests for scripts/resolve.sh and the assumptions docker-compose.yml makes about
# upstream/. No daemon, GPU or checkpoint is needed.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
[[ -f $here/upstream/docker/Dockerfile ]] || { echo "upstream/ is empty: git submodule update --init" >&2; exit 2; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/stack"
cp -r "$here/scripts" "$tmp/stack/"; ln -s "$here/upstream" "$tmp/stack/upstream"
unset ABLIT MODEL_DIR STOCK_DIR ABLIT_DIR IMAGE HOST_PORT

pass=0; fail=0
ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
run()  { ( cd "$tmp/stack" && env "$@" ./scripts/resolve.sh ) >"$tmp/out" 2>&1; }
cenv() { grep -E "^$1=" "$tmp/stack/.generated/compose.env" | head -1 | cut -d= -f2-; }

run; rc=$?
[[ $rc == 0 ]] || cat "$tmp/out"
check "resolve succeeds"                  '(( rc == 0 ))'
check "image tagged by upstream commit"   '[[ "$(cenv TF_IMAGE)" =~ ^nemochonk-nano:[0-9a-f]{12}$ ]]'
check "ports + served name resolved"      '[[ "$(cenv TF_PORT)" == 8000 && "$(cenv TF_HOST_PORT)" == 8893 && "$(cenv TF_SERVED_NAME)" == nemochonk ]]'
check "stock checkpoint by default"       '[[ "$(cenv TF_MODEL_DIR)" == "$HOME/models/NemoChonk-Nano-95B-A7B-Preview" ]]'
stock_pca=$(cenv TF_PCA_FILE)

run ABLIT=1; rc=$?
check "ABLIT=1 picks the Derisked one"    '(( rc == 0 )) && [[ "$(cenv TF_MODEL_DIR)" == *-Derisked && "$(cenv TF_MODEL_REPO)" == Blackfrost-Research/* ]]'
check "draft head differs per checkpoint" '[[ "$(cenv TF_PCA_FILE)" != "$stock_pca" ]]'

echo 'MODEL_DIR=/srv/finetune   # mine' > "$tmp/stack/.env"
run; rc=$?
check "MODEL_DIR in .env wins"            '(( rc == 0 )) && [[ "$(cenv TF_MODEL_DIR)" == /srv/finetune ]]'
rm "$tmp/stack/.env"

run ABLIT=yes; rc=$?
check "bad ABLIT is refused"              '(( rc != 0 )) && grep -q "ABLIT must be 0 or 1" "$tmp/out"'

# What docker-compose.yml relies on in upstream's container.
up=$here/upstream
check "entrypoint honours MODEL_NAME"     'grep -qF -- "--model-name \"\${MODEL_NAME}\"" "$up/docker/entrypoint.sh"'
check "PCA_SIDECAR can be moved"          'grep -qF "PCA_SIDECAR=\"\${PCA_SIDECAR:-" "$up/scripts/config.sh"'
check "Dockerfile takes TARGET"           'grep -q "^ARG TARGET=" "$up/docker/Dockerfile"'

# .env settings must reach the container through the Makefile's compose command.
cp "$here/Makefile" "$here/docker-compose.yml" "$tmp/stack/"
echo 'MAX_SEQ_LEN=1048576   # mine' > "$tmp/stack/.env"
run
compose=$(sed -n 's/^COMPOSE := //p' "$tmp/stack/Makefile")
check ".env settings reach the container" '(cd "$tmp/stack" && $compose config) | grep -q "MAX_SEQ_LEN: \"1048576\""'

echo; echo "$pass passed, $fail failed"
(( fail == 0 ))
