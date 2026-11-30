# rice

Snapshot local du rice Void Linux + dwm, figé depuis la session live du 2026-11-25.
Les fichiers sont copiés **tels quels** : aucun correctif, aucun tri de mes changements précédents.

## Contenu

- `home/` : `.xinitrc`, `.Xresources`, `.bashrc`, `.bash_aliases`, `.bash_logout`, `.profile`, `.inputrc`
- `config/` : alacritty, dunst, fastfetch, gtk-3.0/4.0, libinput-gestures.conf, micro, oh-my-posh, polybar, sxhkd, yazi (une seule flavor Catppuccin Mocha teal)
- `bin/` : scripts actifs de `~/.local/bin`, dont `bar/`, `dmenu-drun`, `next-wallpaper.sh`, `clipboard-history.sh`, `xdg-open`, `yazi`, `chafa`, `xclip`
- `src/` : sources `dwm` et `dmenu` (sans `.git` imbriqués ni `.o`)
- `wallpapers/` : les 5 images de `~/Images/wallpapers`
- `fonts/` : JetBrainsMono Nerd Font, Font Awesome 6 et Maple Mono NF (Regular/Bold/Italic)
- `tools/opt/` : payloads locaux `xclip`, `chafa` + libs
- `system/` : `pkglist.txt` (paquets installés explicitement, `xbps-query -m`) et configs root (clavier, grub, keyd, `zramen.conf`, `99-zram.conf`)

## Exclusions volontaires

- `~/.local/bin/agy` (263 Mo) et `~/.local/bin/oh-my-posh` (14 Mo) : binaires applicatifs, à installer via xbps.
- Polices non utilisées (Maple Mono Light/Medium/SemiBold/etc., Libron).
- `.Xauthority`, historiques, caches, configs Mozilla/Obsidian/OpenCode/glib/pulse.
- Legacy supprimé : `dwmblocks`, `block-keylocks`, `block-megasync`, `block-theme`, `xbindkeys`, patchs `.orig/.rej/.diff` et variantes Yazi inactives.
- Fichiers générés (`colors.toml`, `dunstrc`, `colors.ini`) stockés sous forme de liens relatifs, pas de doublons.
- Binaires compilés dans `src/` : non versionnés, `make` les reconstruit (les `.o` sont ignorés).
- `git` est un paquet système ; le repo ne le duplique pas.

## Restauration

```sh
./bootstrap.sh          # vérifie git et recopie tools/opt vers ~/.local/opt si absent
./deploy.sh             # crée les liens, y compris les liens de thème relatifs, refuse d'écraser l'existant
./deploy.sh --force     # sauvegarde dans ~/.rice-backup/<horodatage> avant de remplacer
```

`deploy.sh` gère aussi les configs root via `sudo` ; le premier déploiement de `zramen.conf` nécessite `--force` pour remplacer le fichier du paquet par un lien.

## Rebuild des binaires locaux

```sh
make -C src/dwm && cp src/dwm/dwm ~/.local/bin/dwm
make -C src/dmenu && cp src/dmenu/dmenu ~/.local/bin/dmenu
pkill -x dwm   # puis relancer la session
```

## Points notables de l'état figé

- Clavier : `setxkbmap -layout fr -variant mac` (inchangé).
- Curseur : `Xcursor.size: 48`, `xrdb -merge ~/.Xresources` au login, GTK `prefer-dark`.
- Rotation fonds : `Ctrl+!` → `next-wallpaper.sh`, dossier `~/Images/wallpapers`.
- Polybar : style `cuts` (adi1090x), une seule barre active (`top` ; `[bar/main]` reste en config), fond de barre et fond des séparateurs `decor` entièrement transparents (`bar-void = #00000000`, alpha 0 mesuré entre les îlots) : aucun voile ni flou — Picom exclut `polybar` de `blur-background-exclude` —, seuls les blocs de modules `#11111b` et les glyphes de découpe sont visibles, primaire `#94e2d5` ; dwm réserve 28 px en bas. Anciennes configs dans `backups/polybar-*.tar.gz`.
- Barres : `Super+b` / `Alt+Maj+b` masque/affiche les barres via `toggle-bars.sh`.
- Picom : `picom -b --backend glx` au login avec `config/picom/picom.conf` (lié dans `~/.config/picom/`) : coins arrondis 12 px (polybar et dmenu exclus), flou `dual_kawase` force 3 sur les fenêtres translucides **sauf la barre** (`class_g = 'Polybar'` — attention, `name = 'polybar'` ne correspondait pas à `polybar-top_eDP-1` car `=` est une égalité stricte), opacité 0,97 active / 0,95 inactive (Alacritty garde 0,88, barre et Firefox restent opaques à 100) ; fallback `xrender`.
- Énergie & Autonomie : TLP 1.10.2 activé via runit. Optimisation PCIe ASPM dynamique via `system/00-macbook-aspm.conf` lié dans `/etc/tlp.d/` (`PCIE_ASPM_ON_BAT=powersave`, `PCIE_ASPM_ON_AC=default`). Mesures réelles de consommation au repos sur batterie à 50% de luminosité (1389/2777, Firefox fermé) :
  - Baseline initiale (scripts Polybar Python) : 8,98 W (~6,0h d'autonomie)
  - Polybar optimisée en pur shell (`8e27f6f`) : 5,06 W (~10,6h d'autonomie)
  - PCIe ASPM `powersave` activé : **3,66 W** (~14,7h d'autonomie théorique sur batterie 54 Wh)
  - Ventilateur piloté par `applesmc`.
- zram : `zramen` (zstd, ~2 GiB, priorité 32767) activé via `/var/service/zramen`, conf liée depuis `system/zramen.conf`.
- Swap zram : `vm.swappiness=100` et `vm.page-cluster=0` via `system/99-zram.conf`, lié dans `/etc/sysctl.d/` et appliqué au boot par `/etc/runit/core-services/08-sysctl.sh`. Compression mesurée : `DATA ≈ 3 × COMPR`.
- dmenu : style de la maquette `~/Documents/Notes/tofi.html` — 40vw×40vh centré, coins arrondis 12 px, contour noir 4 px + bordure bleue `#89b4fa` 3 px, prompt et sélection bleus sur `#45475a`, police Maple Mono NF 11 (comme Alacritty), opacité 0,90 via Picom. Les menus compacts (`power-menu`, `sudo-askpass`) gardent leur hauteur réduite via `-l`.
- Alimentation : clic droit sur l'horloge → `bar/power-menu` (fenêtre dmenu, plus de terminal) ; le mot de passe sudo est demandé par `bar/sudo-askpass` via dmenu. Le bouton power à droite de la barre ouvre le même menu.
- Réveil : `system/zzz.d/40-lock.sh` (lié dans `/etc/zzz.d/suspend/`) lance `lock.sh` et attend que `i3lock` soit actif (≤ 5 s) avant de laisser `zzz` suspendre : l'écran est déjà verrouillé au réveil, sans course entre le verrouillage et la mise en veille.
- Wi-Fi : le SSID est collé à l'icône ; clic gauche = connexions connues, clic droit = scan, le mot de passe est saisi dans dmenu puis enregistré par NetworkManager. Profil `eduroam` (PEAP/MSCHAPv2, identité `joseph.humbert@universite-paris-saclay.fr`, CA HARICA, `DNS:radius.di.u-psud.fr`, mot de passe stocké) présent dans la liste et connectable au clic.
- Tailscale : `tailscaled` activé via runit, `bison` déclaré opérateur ; icône VPN seule dans la barre (bleu `#89b4fa` si actif, gris `#6c7086` si désactivé), bascule au clic + notification, URL d'auth copiée dans le presse-papiers. Désactivé au démarrage (`tailscale down` dans `.xinitrc`).
- Syncthing : module dans la barre avec bascule au clic + notification (clic droit ouvre l'interface web), icône bleue `#89b4fa` comme les autres quand actif, grise sinon. Désactivé au démarrage (plus de lancement automatique dans `.xinitrc`).
- Barre : thème Cuts d'origine (`format-padding = 1`, séparateurs triangles `   `, glyphe power `󰐥`, SSID jusqu'à 18 caractères) ; titre de fenêtre tronqué à 10 caractères (îlot à largeur fixe 12) pour réduire l'espace après le nom de l'app.
- Verrouillage : `lock.sh` centre l'heure, la date et les messages d'état dans le cercle (`*{-pos}` + alignement 0, correction de la ligne de base).
- Batterie : clic gauche alterne `%` / autonomie et affiche toutes les infos en notification (clic droit = infos sans bascule). `battery-notify.sh` (lancé au login) alerte toutes les minutes en décharge à 20% ou moins, en urgence critique avec expiration ~50 s pour éviter l'empilement ; test sans décharge réelle via `BATTERY_TEST_CAPACITY=19 BATTERY_TEST_STATUS=Discharging battery-notify.sh --once`.
- Firefox : `user.js` dans `~/.config/mozilla/firefox/<profil>/` (process count 4/1, déchargement des onglets inactifs, undo réduit à 3), appliqué au démarrage.
- Bordures dwm : active `#94e2d5`, inactive `#11111b`, épaisseur 5 px. Le pixel de bordure est forcé en ARGB opaque (`| 0xff000000` dans `src/dwm/dwm.c`) : sans alpha, Picom en backend GLX interprète la couleur comme prémultipliée et rend un contour cyan/blanc très clair au lieu de la teinte Catppuccin. Redémarrer dwm (`Super+Maj+R`) après `make -C src/dwm`.
- Presse-papiers : `Win+Maj+V` ouvre l'historique des copies précédentes (`clipboard-history.sh` → `clipmenu`, jusqu'à 50 entrées ; `clipmenud` au login) ; `Ctrl+V` et `Ctrl+Maj+V` collent directement dans Alacritty (le script recolle avec `Ctrl+Maj+V` après un choix) ; captures = image en CLIPBOARD + chemin en PRIMARY.
- Yazi : wrapper qui force le driver Chafa sous X11/Alacritty.
- `xdg-open` : wrapper local temporaire ; installer `xdg-utils` (`sudo xbps-install -S xdg-utils`) puis retirer le wrapper.
