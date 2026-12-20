#!/usr/bin/env bash
# Stands in for `docker` while upstream/scripts/start.sh runs: the container
# "exists and is running" with no server in it, and the server start
# (`docker exec -d`) is not run but written to $SHIM_CAPTURE, NUL-separated.
set -euo pipefail
case "$*" in
  "inspect -f {{.State.Running}} "*) echo true ;;
  "inspect "*) ;;
  "exec -d "*) printf '%s\0' "$@" > "$SHIM_CAPTURE" ;;
  "exec "*" pgrep "*) exit 1 ;;
  *) echo "docker-shim: upstream/scripts/start.sh ran 'docker $*', which this stack does not expect" >&2; exit 1 ;;
esac
