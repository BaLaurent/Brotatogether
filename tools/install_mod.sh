#!/usr/bin/env bash
# Install the mod for a Linux Steam Brotato:
#   <game>/override.cfg + <game>/mods/Pasha-Brotatogether.zip, and the loader in the user dir.
# GAME = game folder, USER_DIR = Brotato's user:// folder (defaults: this machine's Steam install).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
GAME=${GAME:-/run/media/octopusman/Games/SteamLibrary/steamapps/common/Brotato}
USER_DIR=${USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/Brotato}

mkdir -p "$GAME/mods" "$USER_DIR"
cp "$ROOT/dist/Pasha-Brotatogether.zip" "$GAME/mods/Pasha-Brotatogether.zip"
cp "$ROOT/loader/override.cfg" "$GAME/override.cfg"
cp "$ROOT/loader/brotatogether_loader.gd" "$USER_DIR/brotatogether_loader.gd"
echo "installed: $GAME/mods/Pasha-Brotatogether.zip, $GAME/override.cfg, $USER_DIR/brotatogether_loader.gd"
