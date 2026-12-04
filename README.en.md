<p align="center"><a href="README.md">Français</a> · <b>English</b></p>

<p align="center"><img src="barre/logo.svg" width="96" alt="Gardien logo"></p>

<h1 align="center">Gardien</h1>

<p align="center">Keeps an eye on your Mac’s CPU, memory, storage and temperature,<br>
and reins in programs that use too much. From the menu bar.</p>

<p align="center">macOS 14 and later · Intel and Apple silicon Macs · by <b>itsj2D</b></p>

---

## What Gardien does

- **A menu bar icon**: CPU and memory stacked on top of each other, green when all is well, red when they’re
  saturated, with recent CPU history. The menu also shows temperature and storage, and lets you act right away.
- **A manager window**: Processes (grouped by app, with the last hour), Performance, Storage, Ports (see and
  release a port) and a Log of everything Gardien has done.
- **Automatic brakes**, from gentlest to strongest: move a program to the background, slow it down, cap its
  CPU, and offer to quit whatever fills up memory. macOS processes are never touched.
- **Per-app limits**: low priority, CPU cap, memory threshold (warn or quit).
- **Disk cleanup**: caches, update leftovers, unfinished installations, the Trash and the largest files in
  your home folder. Gardien always asks before deleting, quits and reopens apps that still use the files, and
  never suggests macOS files.
- **Fans**: sets their minimum speed if the Mac has any (tested on Intel Macs; experimental on Apple silicon).
  On a Mac without fans, this feature doesn’t appear.
- **Notifications** from Gardien; clicking one opens the Log.
- **In English or French**, your choice (see [Language](#language)).

## Installation

1. Download `Gardien-X.Y.Z.pkg` and `Gardien-X.Y.Z.pkg.sha256` from the [releases](../../releases).
2. Check the package, in Terminal, in the folder where you downloaded it:
   ```sh
   shasum -a 256 -c Gardien-*.pkg.sha256      # must answer: OK
   ```
3. Open the package. It isn’t notarized by Apple: if macOS refuses to open it, go to
   System Settings › Privacy & Security › “Open Anyway”.

Gardien needs Apple’s Command Line Tools (for `python3`). If they’re missing, the installation stops and tells
you what to do: `xcode-select --install`.

## Language

Gardien speaks English or French: the app, its menu, its notifications and the `gardien` command.

- **During installation**: the “Installation Type” step offers Français or English. The Mac’s language is
  selected in advance (French if it’s the Mac’s primary language, English otherwise), including when you
  update: check the box. An update keeps all your other settings.
- **Later, without reinstalling**: Settings › General › Language, or in Terminal `gardien language fr`
  (or `en`). The icon and the window switch language within a few seconds.

The choice is saved in `~/.gardien/config.json` (`langue` key). With no language saved (an installation from
before this choice, an update without the installer, or no settings at all), Gardien uses the Mac’s language. Lines already written to the log stay in their original language. Gardien’s French
command names (`gardien statut`…) work in both languages, and each has an English equivalent
(`gardien status`…).

## Authenticity

Official versions are signed by **itsj2D**. SHA-256 fingerprint of the certificate:

```
61:C7:A1:75:8E:D5:2F:75:88:01:17:75:B4:C5:BB:85:13:B5:5C:7E:C5:E9:AB:17:10:E9:5F:FB:72:40:F5:12
```

- In Gardien: Settings › General › About, or the icon’s menu › About Gardien.
- In Terminal: `gardien version`, or `codesign -dvv /Applications/Gardien.app` (line `Authority=itsj2D`).

Gardien checks its own signature and the fingerprint of its `gardien.py` script, and warns you if they’ve been
modified. The fan helper, which runs as administrator, is only installed if its signature is intact.

## Using Terminal

```sh
gardien status              # the top consumers, right now
gardien log                 # the latest actions
gardien pause 30            # pause for 30 minutes (gardien resume to start again)
gardien protect NAME        # never touch NAME
gardien fans auto           # fans managed by macOS
gardien language fr         # Gardien in French (en to switch back to English)
gardien version             # version, author and signature
gardien help                # all commands
```

## Building from source

Apple’s Command Line Tools are all you need. The app is written in Objective-C (AppKit), the monitoring service
in Python 3 (no dependencies).

```sh
barre/construire.sh         # builds /Applications/Gardien.app (Intel + Apple silicon)
barre/paquet.sh             # makes the installer package and its SHA-256 fingerprint on the Desktop
```

An app built without itsj2D’s signing key is signed locally and presents itself as an “unofficial copy”.

The code, its comments and its file names are in French. User-visible text is written in French in the code
and translated through one English table per component (`EN` at the end of `gardien.py`, `barre/Langue.m` for
the app); `barre/verifier-textes.py` reports any text left untranslated.

| File | Role |
|---|---|
| `gardien.py` | the monitoring service (launchd), the brakes and all commands |
| `barre/GardienBarre.m` | the menu bar icon and its menu |
| `barre/Gestionnaire.m` | the window: Processes, Performance, Storage, Ports, Log, Settings |
| `barre/GardienVentilateurs.m` | the fan helper (administrator) |
| `barre/smc.h` | reading sensors and fans (SMC chip) |
| `barre/Securite.h` | signature and integrity checks |
| `barre/Langue.h`, `barre/Langue.m` | the app’s language and its table of English text |
| `barre/verifier-textes.py` | checks that no text is missing from the English tables |
| `barre/paquet/` | installer text (`fr.lproj`, `en.lproj`) and scripts |

## Uninstalling

```sh
gardien fans uninstall        # if fan control is installed
gardien service disable
gardien bar disable
rm -rf /Applications/Gardien.app ~/.gardien
sudo rm /usr/local/bin/gardien
```

## License

© 2026 itsj2D. All rights reserved. The code is public for transparency, but no reuse, modification or
redistribution is allowed without the written consent of itsj2D. See [LICENSE.en](LICENSE.en) (English
translation) and [LICENSE](LICENSE) (French original, the only authoritative text).
