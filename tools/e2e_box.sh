#!/usr/bin/env bash
# Launch N harness-driven Brotato instances in the omabox box (after tools/box_game.sh N).
# P1 hosts, the others join. Characters cycle through CHARS. Extra flags for one player:
# EXTRA_P<n>="--bt-drop-at=2:5". Logs: <box home>/bt/pN/share/Brotato/logs/godot.log
# DELAY_MS=25 puts tools/udp_delay_proxy.py (25 ms each way) between the players and the in-box relay;
# LOSS_PCT=2 also drops 2% of the datagrams each way.
# Usage: [RELAY=127.0.0.1:27700] [DELAY_MS=25 [LOSS_PCT=2]] tools/e2e_box.sh [players=3]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
PLAYERS=${1:-3}
RELAY=${RELAY:-127.0.0.1:27700}
ROOM=${ROOM:-BTTEST}
CHARS=(character_well_rounded character_brawler character_crazy character_ranger)

omabox run -- pkill -x Brotato.x86_64 || true
if [ "$RELAY" = 127.0.0.1:27700 ]; then
	# The box has its own network namespace: the local relay runs inside it (log: <box home>/relay.log).
	omabox run -- pkill -f relay_main.gd || true
	omabox run -- pkill -f udp_delay_proxy.py || true
	rm -f "$(omabox path --home)/relay.log" "$(omabox path --home)/proxy.log"
	omabox run -d -- sh -c "cd '$ROOT' && RELAY_PORT=27700 stdbuf -oL -eL .tools/godot3/godot_server --path relay -s res://relay_main.gd > \$HOME/relay.log 2>&1" >/dev/null
	omabox wait until -- sh -c 'grep -q LISTEN $HOME/relay.log'
	if [ -n "${DELAY_MS:-}" ]; then
		omabox run -d -- sh -c "python3 '$ROOT/tools/udp_delay_proxy.py' 27701 127.0.0.1:27700 $DELAY_MS ${LOSS_PCT:-0} > \$HOME/proxy.log 2>&1" >/dev/null
		omabox wait until -- sh -c 'grep -q PROXY $HOME/proxy.log'
		RELAY=127.0.0.1:27701
	fi
fi
for p in $(seq 1 "$PLAYERS"); do
	rm -f "$(omabox path --home)/bt/p$p/share/Brotato/logs/godot.log"
	role="--bt-join"
	[ "$p" = 1 ] && role="--bt-host --bt-wait-peers=$PLAYERS"
	extra_var="EXTRA_P$p"
	flags="--bt-relay=$RELAY --bt-room=$ROOM --bt-name=P$p $role --bt-autoplay --bt-char=${CHARS[$((p - 1))]} ${!extra_var:-}"
	# stdbuf: Godot block-buffers stdout when it is not a tty, which delays the log lines.
	omabox run -d -- sh -c "XDG_DATA_HOME=\$HOME/bt/p$p/share SteamAppId=1942280 stdbuf -oL -eL \$HOME/game/Brotato.x86_64 $flags" >/dev/null
	echo "started P$p: $flags"
done
