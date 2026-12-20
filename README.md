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

Quand une nouvelle version sort, **tout le monde** doit la mettre à jour, sinon la connexion est
refusée. Pas besoin de désinstaller l'ancienne : la nouvelle la remplace.

1. **Ferme Brotato** s'il est ouvert.
2. Télécharge le nouveau `Brotatogether-Relay-<version>.zip` depuis
   [cette page](https://github.com/BaLaurent/Brotatogether/releases/latest) (tout en bas, rubrique
   « Assets », clique sur le fichier `.zip`). Il arrive dans ton dossier **Téléchargements**.
3. Ouvre le dossier du jeu : dans Steam, clic droit sur **Brotato** > **Gérer** >
   **Parcourir les fichiers locaux**. Une fenêtre s'ouvre, tu dois y voir `Brotato.exe`.
4. Dans **Téléchargements**, double-clique le zip pour l'ouvrir. Appuie sur **Ctrl + A** (tout
   sélectionner) puis **Ctrl + C** (copier).
5. Va dans la fenêtre du dossier du jeu (étape 3), clique dans un espace vide, puis appuie sur
   **Ctrl + V** (coller).
6. Windows demande quoi faire des fichiers qui existent déjà : choisis **« Remplacer les fichiers dans
   la destination »**. C'est normal, c'est ce qui installe la nouvelle version.
7. Dans le dossier du jeu, double-clique **`install-windows.bat`**. Une fenêtre noire s'ouvre et
   affiche « Brotatogether Relay installed » : appuie sur une touche pour la fermer.
   - Si Windows affiche « Windows a protégé votre ordinateur » : clique **Informations
     complémentaires**, puis **Exécuter quand même**.
   - Sur Linux, lance `./install-linux.sh` à la place.
8. Relance Brotato depuis Steam. C'est fini.

Toujours un message d'erreur qui parle de version ou de mods en rejoignant ? Quelqu'un n'a pas la
même version : vérifiez que tout le monde a téléchargé **le même** fichier zip (le numéro de version
est dans son nom) et refait les étapes 1 à 8.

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

When a new version comes out, **everyone** must update, otherwise the connection is refused. No need
to uninstall the old one: the new one replaces it.

1. **Close Brotato** if it is running.
2. Download the new `Brotatogether-Relay-<version>.zip` from
   [this page](https://github.com/BaLaurent/Brotatogether/releases/latest) (at the bottom, under
   "Assets", click the `.zip` file). It lands in your **Downloads** folder.
3. Open the game folder: in Steam, right click **Brotato** > **Manage** > **Browse local files**. A
   window opens and you should see `Brotato.exe` in it.
4. In **Downloads**, double-click the zip to open it. Press **Ctrl + A** (select all), then
   **Ctrl + C** (copy).
5. Go to the game folder window (step 3), click on an empty spot, then press **Ctrl + V** (paste).
6. Windows asks what to do with files that already exist: pick **"Replace the files in the
   destination"**. That is expected, it is what installs the new version.
7. In the game folder, double-click **`install-windows.bat`**. A black window opens and says
   "Brotatogether Relay installed": press any key to close it.
   - If Windows shows "Windows protected your PC": click **More info**, then **Run anyway**.
   - On Linux, run `./install-linux.sh` instead.
8. Start Brotato from Steam again. Done.

Still an error mentioning a version or mods when joining? Someone has a different version: check
that everyone downloaded **the same** zip file (the version number is in its name) and redo steps 1
to 8.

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
