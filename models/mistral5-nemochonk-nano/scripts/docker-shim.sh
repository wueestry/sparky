#!/usr/bin/env bash
# Stands in for `docker` while upstream/start.sh runs. Nothing is started: the
# server's `docker run -d` is written to $SHIM_CAPTURE, and the one-time build of
# the 2-bit head screen (`docker run --rm`, only with Q2_HEAD=1) to
# $SHIM_CAPTURE.q2. Both NUL-separated.
set -euo pipefail
case "${1:-} ${2:-}" in
  "run -d")   printf '%s\0' "$@" > "$SHIM_CAPTURE" ;;
  "run --rm") printf '%s\0' "$@" > "$SHIM_CAPTURE.q2" ;;
  *) echo "docker-shim: upstream/start.sh ran 'docker $*', which this stack does not expect" >&2; exit 1 ;;
esac
