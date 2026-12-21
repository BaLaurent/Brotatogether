# Brotatogether Relay

Online co-op for Brotato (1.2.0.7, up to 4 players) through a small UDP relay server, joined by a room
code. Fork of [Brotatogether](https://github.com/boardengineer/Brotatogether) by boardengineer: Steam
lobbies and Steam P2P are replaced by the relay, and character selection, the co-op shop and in-run
sync are reworked.

## Installation (FR)

1. Télécharge le dernier `Brotatogether-Relay-<version>.zip` depuis la page
   [Releases](https://github.com/BaLaurent/Brotatogether/releases/latest).
2. Dans Steam, désabonne-toi des mods Workshop « Brotatogether » et « Online Co-op » (Tiimo).
3. Steam > Brotato > clic droit > Gérer > Parcourir les fichiers locaux : ça ouvre le dossier du jeu.
4. Extrais **tout** le contenu du zip dans ce dossier (`override.cfg` doit être à côté de `Brotato.exe`).
5. Windows : double-clique `install-windows.bat`. Linux (version native) : lance `./install-linux.sh`.
6. Lance Brotato, puis Menu principal > **Multiplayer** :
   - l'hôte clique **Host** et donne le code de salle affiché aux autres ;
   - les autres tapent le code et cliquent **Join**.

Tout le monde doit avoir **la même version** du mod, sinon la connexion est refusée.

Déconnecté en pleine partie ? Le jeu se reconnecte tout seul pendant 2 minutes. S'il a planté ou a
été relancé, retourne dans **Multiplayer** et clique **Join** avec le même code et le même nom.

Désinstaller : supprime `override.cfg` et `mods/Pasha-Brotatogether.zip` du dossier du jeu.

## Mise à jour (FR)

Nouvelle version ? **Tout le monde** doit la mettre.

### 1. Ferme Brotato

### 2. Télécharge

[Clique ici](https://github.com/BaLaurent/Brotatogether/releases/latest), descends tout en bas :

![Télécharger](docs/guide/fr-2.svg)

### 3. Ouvre le dossier du jeu

Dans Steam :

![Dossier du jeu](docs/guide/fr-3.svg)

### 4. Copie-colle

Double-clique sur le fichier téléchargé, puis :

![Copier-coller](docs/guide/fr-4.svg)

### 5. Remplace

![Remplacer](docs/guide/fr-5.svg)

### 6. Installe

![Installer](docs/guide/fr-6.svg)

(Linux : `./install-linux.sh`)

### 7. Joue ! 🎉

**Ça ne marche pas ?** Tout le monde doit avoir **le même numéro** dans le nom du fichier (`2.3.0`…).

## Install (EN)

1. Download the latest `Brotatogether-Relay-<version>.zip` from
   [Releases](https://github.com/BaLaurent/Brotatogether/releases/latest).
2. In Steam, unsubscribe from the Workshop mods "Brotatogether" and "Online Co-op" (Tiimo).
3. Steam > Brotato > right click > Manage > Browse local files: this opens the game folder.
4. Extract **everything** from the zip into that folder (`override.cfg` must sit next to `Brotato.exe`).
5. Windows: double-click `install-windows.bat`. Linux (native build): run `./install-linux.sh`.
6. Start Brotato, then Main menu > **Multiplayer**:
   - the host clicks **Host** and shares the room code shown;
   - the others type the code and click **Join**.

Everyone needs **the same version** of the mod, otherwise the connection is refused.

Disconnected mid-run? The game reconnects by itself for 2 minutes. If it crashed or was restarted,
go back to **Multiplayer** and click **Join** with the same room code and the same name.

Uninstall: delete `override.cfg` and `mods/Pasha-Brotatogether.zip` from the game folder.

## Update (EN)

New version? **Everyone** must install it.

### 1. Close Brotato

### 2. Download

[Click here](https://github.com/BaLaurent/Brotatogether/releases/latest), scroll to the bottom:

![Download](docs/guide/en-2.svg)

### 3. Open the game folder

In Steam:

![Game folder](docs/guide/en-3.svg)

### 4. Copy and paste

Double-click the downloaded file, then:

![Copy and paste](docs/guide/en-4.svg)

### 5. Replace

![Replace](docs/guide/en-5.svg)

### 6. Install

![Install](docs/guide/en-6.svg)

(Linux: `./install-linux.sh`)

### 7. Play! 🎉

**It does not work?** Everyone must have **the same number** in the file name (`2.3.0`…).

## Layout

- `Pasha-Brotatogether/`: the mod (`net/relay_client.gd` is the relay transport).
- `relay/`: the relay server (Godot 3.6.2 headless, Docker), protocol tests in `relay/tests/`.
- `loader/`: the `override.cfg` loader that makes `mods/` work on the Steam build.
- `tools/`: build, release, lint, relay test/deploy, and the omabox E2E scripts.

## Development

The Steam build of Brotato only loads mods from subscribed Workshop items, so the release ships an
`override.cfg` that swaps in `loader/brotatogether_loader.gd`, which also loads zips from the game's
`mods/` folder.

```sh
python3 tools/build_mod.py         # dist/Pasha-Brotatogether.zip
python3 tools/build_release.py     # dist/Brotatogether-Relay-<version>.zip
python3 tools/make_guide_images.py # docs/guide/*.svg (update guide pictures)
tools/lint_gd.sh                   # gdparse syntax check
tools/test_relay.sh                # relay protocol tests (local relay on port 27799)
tools/deploy_relay.sh              # deploy the relay to the VPS
tools/box_game.sh 3 && DELAY_MS=25 tools/e2e_box.sh 3 && tools/e2e_status.sh 3   # 3-player E2E
```
