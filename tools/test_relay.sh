#!/usr/bin/env bash
# Starts a local relay on RELAY_PORT (default 27799) and runs relay/tests/relay_test.gd against it.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
GODOT=.tools/godot3/godot_server
export RELAY_PORT=${RELAY_PORT:-27799}
LOG=$(mktemp /tmp/bt-relay-test.XXXXXX.log)

# stdbuf: Godot block-buffers stdout when it is not a tty.
stdbuf -oL -eL "$GODOT" --path relay -s res://relay_main.gd > "$LOG" 2>&1 &
RELAY_PID=$!
trap 'kill "$RELAY_PID" 2>/dev/null; wait "$RELAY_PID" 2>/dev/null' EXIT

for _ in $(seq 1 100); do
	grep -q 'LISTEN port=' "$LOG" && break
	kill -0 "$RELAY_PID" 2>/dev/null || { echo "relay exited early:"; cat "$LOG"; exit 1; }
	sleep 0.1
done
grep -q 'LISTEN port=' "$LOG" || { echo "relay never reported LISTEN:"; cat "$LOG"; exit 1; }

timeout 120 stdbuf -oL "$GODOT" --path relay -s res://tests/relay_test.gd
STATUS=$?
if [ "$STATUS" != 0 ]; then
	echo "--- relay log ---"
	cat "$LOG"
fi
rm -f "$LOG"
exit "$STATUS"
