#!/usr/bin/env bash
# Start a built app with a temporary home folder and check that it is still running after 25 seconds.
# This does not replace a test on Catalina.   Usage: scripts/smoke-test.sh path/to/App.app
set -euo pipefail
BUNDLE="${1:?usage: scripts/smoke-test.sh path/to/App.app}"
EXE="$BUNDLE/Contents/MacOS/$(plutil -extract CFBundleExecutable raw -o - "$BUNDLE/Contents/Info.plist")"
TMP="$(mktemp -d)"
HOME="$TMP" arch -x86_64 "$EXE" >"$TMP/run.log" 2>&1 &
PID=$!
for _ in $(seq 25); do
  sleep 1
  if ! kill -0 "$PID" 2>/dev/null; then
    RC=0; wait "$PID" || RC=$?
    tail -n 40 "$TMP/run.log"; echo "error: the app ended early (exit code $RC)" >&2; exit 1
  fi
done
kill "$PID"; wait "$PID" 2>/dev/null || true
grep -iE 'graphics|panic|error' "$TMP/run.log" | head -n 15 || true
echo "smoke test ok"
