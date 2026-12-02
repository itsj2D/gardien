<p align="center"><img src="barre/logo.svg" width="96" alt="Logo de Gardien"></p>

<h1 align="center">Gardien</h1>

<p align="center">Surveille le processeur, la mémoire, le stockage et la température de votre Mac,<br>
et freine les programmes trop gourmands. Depuis la barre des menus.</p>

<p align="center">macOS 14 et plus · Mac Intel et puce Apple · par <b>J2D_dev</b></p>

---

## Ce que fait Gardien

- **Une icône dans la barre des menus** : processeur et mémoire l'un au-dessus de l'autre, verts quand tout va
  bien, rouges quand c'est saturé, avec l'historique récent du processeur. Le menu montre aussi la température
  et le stockage, et permet d'agir tout de suite.
- **Un gestionnaire** : Processus (par app, avec la dernière heure), Performances, Stockage, Ports (voir et
  libérer un port) et Journal de tout ce que Gardien a fait.
- **Des freins automatiques**, du plus doux au plus fort : passer un programme en arrière-plan, le ralentir,
  plafonner son processeur, et proposer de fermer ce qui sature la mémoire. Les processus de macOS ne sont
  jamais touchés.
- **Des limites par app** : priorité basse, plafond de processeur, seuil de mémoire (prévenir ou fermer).
- **Le nettoyage du disque** : caches, restes de mises à jour, installations inachevées, Corbeille et fichiers
  les plus lourds de votre dossier. Gardien demande toujours avant de supprimer, ferme puis rouvre les apps
  qui utilisent encore les fichiers, et ne propose jamais de fichiers de macOS.
- **Les ventilateurs** : réglage de leur vitesse minimale si le Mac en a (testé sur Mac Intel ; expérimental
  sur puce Apple). Sur un Mac sans ventilateur, la fonction n'apparaît pas.
- **Des notifications** au nom de Gardien ; un clic ouvre le Journal.

## Installation

1. Téléchargez `Gardien-X.Y.Z.pkg` et `Gardien-X.Y.Z.pkg.sha256` depuis les
   [versions publiées](../../releases).
2. Vérifiez le paquet, dans le Terminal, dans le dossier où vous l'avez téléchargé :
   ```sh
   shasum -a 256 -c Gardien-*.pkg.sha256      # doit répondre : OK
   ```
3. Ouvrez le paquet. Il n'est pas certifié par Apple : si macOS refuse de l'ouvrir, allez dans
   Réglages Système › Confidentialité et sécurité › « Ouvrir quand même ».

Gardien a besoin des outils de ligne de commande d'Apple (pour `python3`). S'ils manquent, l'installation
s'arrête et indique quoi faire : `xcode-select --install`.

## Authenticité

Les versions officielles sont signées par **J2D_dev**. Empreinte SHA-256 du certificat :

```
E3:D6:E2:93:85:81:8A:CF:3F:59:80:21:01:72:D3:6C:C3:BA:A0:AC:17:CB:D7:41:0F:35:C1:9E:88:B3:D9:C9
```

- Dans Gardien : Paramètres › Général › À propos, ou menu de l'icône › À propos de Gardien.
- Dans le Terminal : `gardien version`, ou `codesign -dvv /Applications/Gardien.app` (ligne `Authority=J2D_dev`).

Gardien vérifie lui-même sa signature et l'empreinte de son script `gardien.py`, et prévient s'ils ont été
modifiés. Le programme d'aide des ventilateurs, qui tourne en administrateur, n'est installé que si sa
signature est intacte.

## Utilisation dans le Terminal

```sh
gardien statut              # les plus gros consommateurs, maintenant
gardien journal             # les dernières actions
gardien pause 30            # pause de 30 minutes (gardien reprendre pour relancer)
gardien proteger NOM        # ne jamais toucher à NOM
gardien ventilateurs auto   # ventilateurs gérés par macOS
gardien version             # version, auteur et signature
gardien aide                # toutes les commandes
```

## Construire depuis les sources

Il suffit des outils de ligne de commande d'Apple. L'app est écrite en Objective-C (AppKit), le service de
surveillance en Python 3 (sans dépendance).

```sh
barre/construire.sh         # construit /Applications/Gardien.app (Intel + puce Apple)
barre/paquet.sh             # fabrique le paquet d'installation et son empreinte SHA-256 sur le Bureau
```

Une app construite sans la clé de signature de J2D_dev est signée localement et se présente comme une
« copie non officielle ».

| Fichier | Rôle |
|---|---|
| `gardien.py` | le service de surveillance (launchd), les freins et toutes les commandes |
| `barre/GardienBarre.m` | l'icône de la barre des menus et son menu |
| `barre/Gestionnaire.m` | la fenêtre : Processus, Performances, Stockage, Ports, Journal, Paramètres |
| `barre/GardienVentilateurs.m` | le programme d'aide des ventilateurs (administrateur) |
| `barre/smc.h` | lecture des capteurs et des ventilateurs (puce SMC) |
| `barre/Securite.h` | contrôle de la signature et de l'intégrité |
| `barre/paquet/` | textes et scripts de l'installeur |

## Désinstaller

```sh
gardien ventilateurs desinstaller     # si le réglage des ventilateurs est installé
gardien service desactiver
gardien barre desactiver
rm -rf /Applications/Gardien.app ~/.gardien
sudo rm /usr/local/bin/gardien
```

## Licence

© 2026 J2D_dev. Tous droits réservés. Le code est public pour la transparence, mais aucune réutilisation,
modification ou redistribution n'est permise sans l'accord écrit de J2D_dev. Voir [LICENSE](LICENSE).
