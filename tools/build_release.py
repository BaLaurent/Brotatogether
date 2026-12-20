#!/usr/bin/env python3
"""Build dist/Brotatogether-Relay-<version>.zip: extract into the Brotato game folder, then run the installer.

Contents: override.cfg, mods/Pasha-Brotatogether.zip, brotatogether_loader.gd,
install-windows.bat, install-linux.sh, README.txt. Run tools/build_mod.py first.
"""
import json
import pathlib
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
LOADER = ROOT / "loader"

INSTALL_BAT = r"""@echo off
rem Brotatogether Relay: copies the mod loader into Brotato's user folder.
rem Run it from the Brotato game folder after extracting the release zip there.
cd /d "%~dp0"
if not exist "Brotato.exe" (
  echo This file must be in the Brotato game folder, next to Brotato.exe.
  pause
  exit /b 1
)
if not exist "%APPDATA%\Brotato" mkdir "%APPDATA%\Brotato"
copy /y "brotatogether_loader.gd" "%APPDATA%\Brotato\brotatogether_loader.gd" >nul
if errorlevel 1 (
  echo Copy failed.
  pause
  exit /b 1
)
echo Brotatogether Relay installed. Start Brotato from Steam.
pause
"""

INSTALL_SH = """#!/usr/bin/env sh
# Brotatogether Relay: copies the mod loader into Brotato's user folder (native Linux build).
# Run it from the Brotato game folder after extracting the release zip there.
set -e
cd "$(dirname "$0")"
[ -f Brotato.x86_64 ] || { echo "Run this from the Brotato game folder (next to Brotato.x86_64)."; exit 1; }
USER_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/Brotato"
mkdir -p "$USER_DIR"
cp brotatogether_loader.gd "$USER_DIR/brotatogether_loader.gd"
echo "Brotatogether Relay installed. Start Brotato from Steam."
"""

README = """Brotatogether Relay {version}
==============================

FR
--
1. Dans Steam, desabonne-toi des mods Workshop "Brotatogether" et "Online Co-op" (Tiimo).
2. Steam > Brotato > clic droit > Gerer > Parcourir les fichiers locaux : ca ouvre le dossier du jeu.
3. Extrais TOUT le contenu de ce zip dans ce dossier (override.cfg doit etre a cote de Brotato.exe).
4. Windows : double-clique install-windows.bat. Linux (version native) : lance ./install-linux.sh.
5. Lance Brotato. Menu principal > Multiplayer.
   - L'hote clique "Host" et donne le code de salle aux autres.
   - Les autres tapent le code et cliquent "Join".
Tout le monde doit avoir la meme version de ce mod.
Desinstaller : supprime override.cfg et mods\\Pasha-Brotatogether.zip du dossier du jeu.

EN
--
1. In Steam, unsubscribe from the Workshop mods "Brotatogether" and "Online Co-op" (Tiimo).
2. Steam > Brotato > right click > Manage > Browse local files: this opens the game folder.
3. Extract EVERYTHING from this zip into that folder (override.cfg must sit next to Brotato.exe).
4. Windows: double-click install-windows.bat. Linux (native build): run ./install-linux.sh.
5. Start Brotato. Main menu > Multiplayer.
   - The host clicks "Host" and shares the room code.
   - The others type the code and click "Join".
Everyone needs the same version of this mod.
Uninstall: delete override.cfg and mods/Pasha-Brotatogether.zip from the game folder.
"""


def main() -> None:
    mod_zip = DIST / "Pasha-Brotatogether.zip"
    version = json.loads((ROOT / "Pasha-Brotatogether" / "manifest.json").read_text())["version_number"]
    out = DIST / f"Brotatogether-Relay-{version}.zip"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.write(LOADER / "override.cfg", "override.cfg")
        zf.write(LOADER / "brotatogether_loader.gd", "brotatogether_loader.gd")
        zf.write(mod_zip, "mods/Pasha-Brotatogether.zip")
        zf.writestr("install-windows.bat", INSTALL_BAT.replace("\n", "\r\n"))
        info = zipfile.ZipInfo("install-linux.sh")
        info.external_attr = 0o755 << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        zf.writestr(info, INSTALL_SH)
        zf.writestr("README.txt", README.format(version=version).replace("\n", "\r\n"))
    print(f"{out}: version {version}")


if __name__ == "__main__":
    main()
