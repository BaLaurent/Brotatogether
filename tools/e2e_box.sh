#!/usr/bin/env bash
# Launch N harness-driven Brotato instances in the omabox box (after tools/box_game.sh N).
# P1 hosts, the others join. Characters cycle through CHARS. Extra flags for one player:
# EXTRA_P<n>="--bt-drop-at=2:5". Logs: <box home>/bt/pN/share/Brotato/logs/godot.log
# Usage: RELAY=127.0.0.1:27700 tools/e2e_box.sh [players=3]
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
	omabox run -d -- sh -c "cd '$ROOT' && RELAY_PORT=27700 stdbuf -oL -eL .tools/godot3/godot_server --path relay -s res://relay_main.gd > \$HOME/relay.log 2>&1" >/dev/null
	omabox wait until -- sh -c 'grep -q LISTEN $HOME/relay.log'
fi
for p in $(seq 1 "$PLAYERS"); do
	rm -f "$(omabox path --home)/bt/p$p/share/Brotato/logs/godot.log"
	role="--bt-join"
	[ "$p" = 1 ] && role="--bt-host --bt-wait-peers=$PLAYERS"
	extra_var="EXTRA_P$p"
	flags="--bt-relay=$RELAY --bt-room=$ROOM --bt-name=P$p $role --bt-autoplay --bt-char=${CHARS[$((p - 1))]} ${!extra_var:-}"
	omabox run -d -- sh -c "XDG_DATA_HOME=\$HOME/bt/p$p/share SteamAppId=1942280 \$HOME/game/Brotato.x86_64 $flags" >/dev/null
	echo "started P$p: $flags"
done
