#!/usr/bin/env bash
# Prepare N isolated Brotato players inside the omabox box for E2E runs.
# The box must be up with the real game bound read-only at /mnt/brotato:
#   OMABOX_RENDER_NODE=/dev/dri/renderD129 omabox up --xwayland --idle 0 --ro-bind "$GAME:/mnt/brotato"
# Creates <box home>/game (exe copy + pck symlink + override.cfg + mods/) and, per player,
# <box home>/bt/pN/share/Brotato with the loader and a copy of the host user's save.
# Usage: tools/box_game.sh [players=3]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
GAME=${GAME:-/run/media/octopusman/Games/SteamLibrary/steamapps/common/Brotato}
SAVE_SRC=${SAVE_SRC:-$HOME/.local/share/Brotato/76561198057256902}
PLAYERS=${1:-3}
H=$(cd "$ROOT" && omabox path --home)
G="$H/game"

mkdir -p "$G/mods"
cp "$GAME/Brotato.x86_64" "$GAME/libsteam_api.so" "$GAME/steam_data.json" "$G/"
ln -sfn /mnt/brotato/Brotato.pck "$G/Brotato.pck"
cp "$ROOT/loader/override.cfg" "$G/override.cfg"
cp "$ROOT/dist/Pasha-Brotatogether.zip" "$G/mods/"

for p in $(seq 1 "$PLAYERS"); do
	U="$H/bt/p$p/share/Brotato"
	rm -rf "$H/bt/p$p"
	mkdir -p "$U/user"
	cp "$ROOT/loader/brotatogether_loader.gd" "$U/"
	cp "$SAVE_SRC/save_v3_0.json" "$SAVE_SRC/settings.json" "$U/user/"
done
echo "box game ready: $G, players 1..$PLAYERS"
