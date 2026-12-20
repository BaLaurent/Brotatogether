#!/usr/bin/env bash
# Summarize the box E2E from the instances' stdout logs (godot.log is only flushed on errors).
# Usage: tools/e2e_status.sh [wait_wave] [timeout_s]  -- waits until every peer logs
# "BTWAVE start wave=<wait_wave>" (if given), then prints each peer's key lines and error counts.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
H=$(cd "$ROOT" && omabox path --home)
WAVE=${1:-}
TIMEOUT=${2:-480}
BAD='Nil to|unkown client focus|Invalid focus dict|Focus emulator signal not triggered|SCRIPT ERROR|Parse Error'

peer_logs() { grep -l -a "BTHARNESS armed" "$H"/run-*.log 2>/dev/null; }

if [ -n "$WAVE" ]; then
	end=$((SECONDS + TIMEOUT))
	while [ $SECONDS -lt $end ]; do
		total=$(peer_logs | wc -l)
		done_n=$(grep -l -a "BTWAVE start wave=$WAVE" $(peer_logs) 2>/dev/null | wc -l)
		[ "$total" -gt 0 ] && [ "$done_n" -ge "$total" ] && break
		sleep 10
	done
fi

for f in $(peer_logs); do
	name=$(grep -ao 'name=P[0-9]' "$f" | head -1)
	echo "== $name ($f)"
	grep -a "BTSEL screen=character" "$f" | tail -1
	grep -aE "^BTWAVE|^BTSHOP enter|^BTREJOIN" "$f" | tail -8
	grep -a "BTSYNC" "$f" | tail -2
	grep -a " hb " "$f" | tail -1 | cut -c1-140
	echo "bad lines: $(grep -acE "$BAD" "$f")"
	grep -aE "$BAD" "$f" | sort | uniq -c | sort -rn | head -5
done
exit 0
