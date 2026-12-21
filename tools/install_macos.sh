#!/usr/bin/env bash
# Install / re-install Brotatogether Relay on the macOS Steam build of Brotato. Idempotent: run it
# after every game update; it copies only files that are missing or differ, and never deletes.
#   <game>/mods/Pasha-Brotatogether.zip          (ModLoader: game_install_dir/mods, next to Brotato.app)
#   <game>/Brotato.app/Contents/MacOS/override.cfg (Godot 3 reads override.cfg next to the executable)
#   <user>/brotatogether_loader.gd               (user:// on macOS)
# GAME / USER_DIR override the defaults. Builds dist/ from the repo if the mod zip is missing.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
GAME=${GAME:-$HOME/Library/Application Support/Steam/steamapps/common/Brotato}
USER_DIR=${USER_DIR:-$HOME/Library/Application Support/Brotato}
EXE_DIR="$GAME/Brotato.app/Contents/MacOS"
MOD_ZIP="$ROOT/dist/Pasha-Brotatogether.zip"
GAME_VERSION_EXPECTED=1.2.0.7

[ -x "$EXE_DIR/Brotato" ] || { echo "Brotato not found in: $GAME" >&2; exit 1; }
if pgrep -x Brotato >/dev/null; then echo "Brotato is running: quit it first." >&2; exit 1; fi

[ -f "$MOD_ZIP" ] || python3 "$ROOT/tools/build_mod.py"

mod_version() {  # version_number from the manifest inside a mod zip, or "none"
	[ -f "$1" ] || { echo none; return; }
	unzip -p "$1" mods-unpacked/Pasha-Brotatogether/manifest.json |
		python3 -c 'import json,sys; print(json.load(sys.stdin)["version_number"])'
}

game_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$GAME/Brotato.app/Contents/Info.plist")
[ "$game_version" = "$GAME_VERSION_EXPECTED" ] ||
	echo "WARNING: Brotato $game_version, mod made for $GAME_VERSION_EXPECTED: it may not work."

src_version=$(mod_version "$MOD_ZIP")
dst_version=$(mod_version "$GAME/mods/Pasha-Brotatogether.zip")
echo "mod: repo $src_version, installed $dst_version"

changed=0
install_file() {  # src dst: copy only if dst is missing or different
	if [ -f "$2" ] && cmp -s "$1" "$2"; then
		echo "ok       $2"
	else
		mkdir -p "$(dirname "$2")"
		cp "$1" "$2"
		echo "copied   $2"
		changed=1
	fi
}
install_file "$MOD_ZIP" "$GAME/mods/Pasha-Brotatogether.zip"
install_file "$ROOT/loader/override.cfg" "$EXE_DIR/override.cfg"
install_file "$ROOT/loader/brotatogether_loader.gd" "$USER_DIR/brotatogether_loader.gd"

[ "$changed" = 1 ] && echo "Brotatogether Relay $src_version installed." || echo "Already up to date ($src_version)."
