# MenuBar Monitor

Petite app de la barre des menus macOS : la charge du Mac en un coup d'œil, et surtout **qui fait quoi** : ce qui tourne,
qui l'a lancé (Claude, Codex, toi, une app, macOS) et ce que ça coûte, avec Ouvrir et Arrêter sur chaque ligne.

- **Icône** : deux mini-jauges, CPU puis mémoire. En couleur de la barre au calme, orange (CPU ≥ 70 %, pression mémoire
  élevée ou mémoire ≥ 90 %), rouge (CPU ≥ 90 % ou pression critique).
- **Lanceurs** : tout est rangé par qui l'a lancé, dans cet ordre : Claude, Codex, Plus de session (parent disparu,
  à vérifier), Toi (Terminal, VS Code…), Docker, Apps, macOS (services, système, root).
- **Noms lisibles** : « Site Atelier » plutôt que `vite`, « Site Atelier, copie Codex » pour un worktree,
  « Script Python replay.py », « Serveur MCP rea-agents », « Tunnel SSH vers… ». Les processus identiques sont réunis
  (« 6 scripts Python replay.py », bouton « Tout arrêter », toujours confirmé). Chaque ligne a une explication
  (survol, ou inspecteur de la fenêtre) : ce que c'est et ce que provoque l'arrêt.
- **Panneau** (360 pt de large, environ 490 pt de haut) : verdict en clair (« Ton Mac est tranquille », « chargé »,
  « saturé », avec la cause), mini-jauges, puis Claude, Codex, Plus de session et Toi ligne par ligne (4 au plus, ce
  qui dépasse 1 % du CPU ou 300 Mo, et les serveurs) ; Docker, Apps et macOS sur une ligne qui ouvre la fenêtre sur eux.
- **Fenêtre** (« Tout voir », une seule instance, 920 × 620 pt) : barre latérale par lanceur, liste au centre, inspecteur
  à droite (explication, chaîne des parents, dossier ouvrable dans le Finder, branche git, commande, CPU, mémoire, PID).
  Recherche (nom, projet, port, commande). Tri A–Z, CPU ou Mémoire, dans le panneau comme dans la fenêtre, retenu d'une
  ouverture à l'autre ; le chiffre qui sert au tri est en gras dans chaque ligne. Icône dans le Dock seulement pendant l'ouverture.
  Le CPU d'un processus est sa part du Mac entier : %CPU de `ps` (compté par cœur) divisé par `hw.ncpu`.
- **Arrêt** : SIGTERM, ⌘Q pour une app ou `docker stop`. En 1 clic pour les serveurs de dev et les conteneurs, avec
  confirmation dans la ligne pour le reste. « Forcer » (SIGKILL) apparaît seulement si le processus vit encore après 5 s.
- **Jamais arrêtable** (cadenas) : processus root ou d'un autre utilisateur, système (`/System/Library`, `/usr/libexec`,
  `/usr/sbin`…), critiques (WindowServer, Dock, Finder…), l'app elle-même, Claude et Codex (apps et CLI).
  Juste avant le signal, l'app revérifie que le PID a toujours le même exécutable.
- **Léger** : panneau fermé, seuls les compteurs du noyau, toutes les 5 s. `ps`, `lsof` et `docker` ne tournent que
  panneau ouvert, toutes les 3 s.

## Construire et lancer

```bash
scripts/build-app.sh
open "build/MenuBar Monitor.app"
```

Installation dans `/Applications` avec ouverture à chaque session : `scripts/install.sh`
(à relancer après chaque modification). Pour ne plus l'ouvrir au démarrage :
`"/Applications/MenuBar Monitor.app/Contents/MacOS/MenuBarMonitor" --login-item off`, ou Réglages Système > Général > Ouverture.

Tests : `swift test`. macOS 14 ou plus récent ; aucune dépendance.

## Vérifier sans toucher à l'écran

```bash
B="build/MenuBar Monitor.app/Contents/MacOS/MenuBarMonitor"
"$B" --snapshot                       # ce que voit le panneau, en JSON
"$B" --stop <pid>                     # même code que le bouton ⏹
"$B" --force <pid>                    # même code que « Forcer »
"$B" --render-preview /chemin/p.png   # panneau en PNG (+ --window [--select codex], --dark, --demo-states) et icône
"$B" --report-status-item             # lance l'app et indique sur stderr si l'icône est visible et la taille du panneau
"$B" --self-test-window               # ouvre deux fois la fenêtre hors écran : instance unique, Dock, puis la ferme
```

Sur macOS 26 et suivants, les icônes de la barre des menus sont dessinées par le système (MenuBarAgent) et
n'apparaissent plus dans la liste des fenêtres de l'app : d'où `--report-status-item`.
