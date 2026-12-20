# Brotatogether Relay

Online co-op for Brotato (1.2.0.7, up to 4 players) through a small UDP relay server, joined by a room
code. Fork of [Brotatogether](https://github.com/boardengineer/Brotatogether) by boardengineer: Steam
lobbies and Steam P2P are replaced by the relay, and character selection, the co-op shop and in-run
sync are reworked.

## Install (players)

Download `Brotatogether-Relay-<version>.zip` from the Releases page and follow its `README.txt`:
extract it into the Brotato game folder, run `install-windows.bat` (or `install-linux.sh`), start the
game, then Multiplayer. The host clicks Host and shares the room code; the others type it and click
Join. Everyone needs the same version.

The Steam build of Brotato only loads mods from subscribed Workshop items, so the release ships an
`override.cfg` that swaps in `loader/brotatogether_loader.gd`, which also loads zips from the game's
`mods/` folder.

## Layout

- `Pasha-Brotatogether/`: the mod (`net/relay_client.gd` is the relay transport).
- `relay/`: the relay server (Godot 3.6.2 headless, Docker), protocol tests in `relay/tests/`.
- `loader/`: the `override.cfg` loader that makes `mods/` work on the Steam build.
- `tools/`: build, release, lint, relay test/deploy, and the omabox E2E scripts.

## Development

```sh
python3 tools/build_mod.py         # dist/Pasha-Brotatogether.zip
python3 tools/build_release.py     # dist/Brotatogether-Relay-<version>.zip
tools/lint_gd.sh                   # gdparse syntax check
tools/test_relay.sh                # relay protocol tests (local relay on port 27799)
tools/deploy_relay.sh              # deploy the relay to the VPS
tools/box_game.sh 3 && DELAY_MS=25 tools/e2e_box.sh 3 && tools/e2e_status.sh 3   # 3-player E2E
```
