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

Il y a une nouvelle version ? **Tout le monde** doit la mettre. Sinon, on ne peut pas jouer ensemble.

Suis les étapes **une par une**, dans l'ordre. Ne saute aucune étape.

**Étape 1 : ferme le jeu.**
Si Brotato est ouvert, quitte-le.

**Étape 2 : télécharge le nouveau fichier.**
- Clique sur ce lien : https://github.com/BaLaurent/Brotatogether/releases/latest
- Descends tout en bas de la page. Tu vois le mot **Assets**.
- Sous **Assets**, clique sur le fichier dont le nom commence par **`Brotatogether-Relay-`**.
- ⚠️ **Ne clique PAS** sur « Source code ». Ce n'est pas le bon.
- Le fichier se télécharge. Il va dans ton dossier **Téléchargements**.

**Étape 3 : ouvre le dossier du jeu.**
- Ouvre **Steam**.
- Dans ta liste de jeux, fais un **clic droit** sur **Brotato**.
- Clique sur **Gérer**.
- Clique sur **Parcourir les fichiers locaux**.
- Une fenêtre s'ouvre. Tu dois y voir **Brotato** (ou **Brotato.exe**). Si oui, c'est le bon dossier.
- **Laisse cette fenêtre ouverte.**

**Étape 4 : copie le contenu du fichier téléchargé.**
- Ouvre ton dossier **Téléchargements**.
- **Double-clique** sur le fichier **`Brotatogether-Relay-...`** de l'étape 2. Il s'ouvre et montre
  plusieurs fichiers.
- Appuie sur la touche **Ctrl** et, sans la lâcher, appuie sur **A**. Tout devient bleu.
- Appuie sur la touche **Ctrl** et, sans la lâcher, appuie sur **C**. Ça copie.

**Étape 5 : colle dans le dossier du jeu.**
- Retourne dans la fenêtre du dossier du jeu (étape 3).
- Clique **une fois** dans un espace blanc de la fenêtre (pas sur un fichier).
- Appuie sur la touche **Ctrl** et, sans la lâcher, appuie sur **V**. Ça colle.

**Étape 6 : remplace les anciens fichiers.**
- Windows ouvre une petite fenêtre qui dit que les fichiers existent déjà.
- Clique sur **« Remplacer les fichiers dans la destination »**.
- C'est normal, ce n'est pas grave. C'est comme ça qu'on met la nouvelle version.

**Étape 7 : lance l'installation.**
- Dans le dossier du jeu, trouve **`install-windows`** (son icône est une petite roue dentée).
- **Double-clique** dessus.
- Si une fenêtre bleue dit « Windows a protégé votre ordinateur » : clique sur **Informations
  complémentaires**, puis sur **Exécuter quand même**. C'est normal.
- Une fenêtre noire s'ouvre et écrit **« Brotatogether Relay installed »**.
- Appuie sur n'importe quelle touche du clavier. La fenêtre noire se ferme.
- (Sur Linux : lance `./install-linux.sh` à la place.)

**Étape 8 : joue !**
Lance Brotato depuis Steam. C'est fini. 🎉

**Ça ne marche pas ?**
Si un message d'erreur parle de « version » ou de « mods » quand tu rejoins la partie, c'est que
quelqu'un n'a pas la même version que les autres. Regardez tous le nom du fichier téléchargé à
l'étape 2 : le numéro doit être **le même pour tout le monde**. Celui qui a un numéro différent
recommence depuis l'étape 1.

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

Is there a new version? **Everyone** must install it. Otherwise you cannot play together.

Follow the steps **one by one**, in order. Do not skip any step.

**Step 1: close the game.**
If Brotato is open, quit it.

**Step 2: download the new file.**
- Click this link: https://github.com/BaLaurent/Brotatogether/releases/latest
- Scroll all the way down. You see the word **Assets**.
- Under **Assets**, click the file whose name starts with **`Brotatogether-Relay-`**.
- ⚠️ Do **NOT** click "Source code". That is the wrong one.
- The file downloads. It goes into your **Downloads** folder.

**Step 3: open the game folder.**
- Open **Steam**.
- In your game list, **right click** on **Brotato**.
- Click **Manage**.
- Click **Browse local files**.
- A window opens. You should see **Brotato** (or **Brotato.exe**) in it. If yes, it is the right folder.
- **Keep this window open.**

**Step 4: copy what is inside the downloaded file.**
- Open your **Downloads** folder.
- **Double-click** the **`Brotatogether-Relay-...`** file from step 2. It opens and shows several files.
- Hold the **Ctrl** key and press **A**. Everything turns blue.
- Hold the **Ctrl** key and press **C**. This copies.

**Step 5: paste into the game folder.**
- Go back to the game folder window (step 3).
- Click **once** on an empty white spot in the window (not on a file).
- Hold the **Ctrl** key and press **V**. This pastes.

**Step 6: replace the old files.**
- Windows opens a small window saying the files already exist.
- Click **"Replace the files in the destination"**.
- This is normal, nothing bad happens. This is how the new version gets in.

**Step 7: run the installer.**
- In the game folder, find **`install-windows`** (its icon is a small gear).
- **Double-click** it.
- If a blue window says "Windows protected your PC": click **More info**, then **Run anyway**. This is
  normal.
- A black window opens and says **"Brotatogether Relay installed"**.
- Press any key on the keyboard. The black window closes.
- (On Linux: run `./install-linux.sh` instead.)

**Step 8: play!**
Start Brotato from Steam. You are done. 🎉

**It does not work?**
If an error message mentions "version" or "mods" when you join, someone does not have the same
version as the others. Everyone looks at the name of the file downloaded in step 2: the number must
be **the same for everyone**. Whoever has a different number starts again from step 1.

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
tools/lint_gd.sh                   # gdparse syntax check
tools/test_relay.sh                # relay protocol tests (local relay on port 27799)
tools/deploy_relay.sh              # deploy the relay to the VPS
tools/box_game.sh 3 && DELAY_MS=25 tools/e2e_box.sh 3 && tools/e2e_status.sh 3   # 3-player E2E
```
