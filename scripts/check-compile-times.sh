#!/bin/sh
# Fails if any Swift function body or expression takes longer than the limit to type-check.
# Usage: scripts/check-compile-times.sh [limit-ms]   (default 100)
set -eu
LIMIT_MS="${1:-100}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOG="$(mktemp -t openbp-compile-times)"
trap 'rm -f "$LOG"' EXIT
FLAGS="-Xfrontend -warn-long-function-bodies=$LIMIT_MS -Xfrontend -warn-long-expression-type-checking=$LIMIT_MS"

status=0
# 1. BPKit package (library + tests).
(
  cd "$ROOT/ios/BPKit"
  # Own scratch folder, cleaned each time: an incremental build would skip unchanged files and miss them.
  SCRATCH=".build/compile-times"
  rm -rf "$SCRATCH"
  # shellcheck disable=SC2086
  swift build --scratch-path "$SCRATCH" --build-tests $(for f in $FLAGS; do printf -- '-Xswiftc %s ' "$f"; done) 2>&1
) >"$LOG" || { cat "$LOG"; echo "pre-commit: swift build failed"; exit 1; }

# 2. Fixture generator (a single-file script).
# shellcheck disable=SC2086
swiftc -typecheck $FLAGS "$ROOT/protocol/tools/MakeFixtures.swift" >>"$LOG" 2>&1 || {
  cat "$LOG"; echo "pre-commit: MakeFixtures.swift does not compile"; exit 1; }

SLOW="$(grep -E "took [0-9]+ms to type-check|reasonable time" "$LOG" | sed -E 's/\x1b\[[0-9;]*m//g' | sort -u || true)"
if [ -n "$SLOW" ]; then
  echo "pre-commit: slow Swift type-checking (limit ${LIMIT_MS} ms). Split these expressions or add types:"
  echo "$SLOW" | sed -E 's/^/  /' | sort -t' ' -k4 -rn
  status=1
fi
exit $status
