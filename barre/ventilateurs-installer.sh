#!/bin/bash
# © 2026 itsj2D. Tous droits réservés.
# Installe ou retire le programme d'aide des ventilateurs. Lancé en root par
# « gardien ventilateurs installer | desinstaller » (macOS demande alors le mot de passe administrateur).
#
#   ventilateurs-installer.sh installer   BINAIRE  CONFIG.json
#   ventilateurs-installer.sh desinstaller
set -euo pipefail

LABEL="local.gardien.ventilateurs"
DEST="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
ORIGINE_DOSSIER="/Library/Application Support/Gardien"
JOURNAL="/Library/Logs/GardienVentilateurs.log"      # journal technique : reste en français

# Messages affichés, dans la langue de Gardien (GARDIEN_LANGUE, transmise par gardien.py)
if [ "${GARDIEN_LANGUE:-fr}" = "en" ]; then
    M_ADMIN="Must be run as an administrator."
    M_BINAIRE="helper missing"
    M_REGLAGES="settings missing"
    M_INTROUVABLE="Helper not found:"
    M_REFUSE="Helper refused: missing or invalid signature (modified file?)."
    M_CHEMIN="Invalid settings path"
    M_INSTALLE="Fan control installed."
    M_DESINSTALLE="Fan control uninstalled: macOS manages the fans again."
    M_USAGE="usage:"
else
    M_ADMIN="À lancer en administrateur."
    M_BINAIRE="binaire manquant"
    M_REGLAGES="réglages manquants"
    M_INTROUVABLE="Programme d'aide introuvable :"
    M_REFUSE="Programme d'aide refusé : signature absente ou invalide (fichier modifié ?)."
    M_CHEMIN="Chemin des réglages invalide"
    M_INSTALLE="Réglage des ventilateurs installé."
    M_DESINSTALLE="Réglage des ventilateurs désinstallé : ils sont de nouveau gérés par macOS."
    M_USAGE="usage :"
fi

[ "$(id -u)" -eq 0 ] || { echo "$M_ADMIN" >&2; exit 1; }

case "${1:-}" in
  installer)
    SRC="${2:?$M_BINAIRE}"
    CONFIG="${3:?$M_REGLAGES}"
    [ -f "$SRC" ] && [ ! -L "$SRC" ] || { echo "$M_INTROUVABLE $SRC" >&2; exit 1; }
    # il va tourner en root : seulement s'il est intact et que c'est bien le programme d'aide de Gardien
    if ! /usr/bin/codesign --verify --strict -R='identifier "local.gardien.ventilateurs"' "$SRC" 2>/dev/null; then
        echo "$M_REFUSE" >&2
        exit 1
    fi
    AUTEUR="$(/usr/bin/codesign -dvv "$SRC" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
    case "$CONFIG" in /*) ;; *) echo "$M_CHEMIN" >&2; exit 1 ;; esac

    launchctl bootout "system/$LABEL" 2>/dev/null || true
    mkdir -p /Library/PrivilegedHelperTools
    # copie root, non modifiable par l'utilisateur : c'est elle que launchd lance en root
    install -o root -g wheel -m 755 "$SRC" "$DEST"
    echo "$(date '+%Y-%m-%d %H:%M:%S')  installé, signé par ${AUTEUR:-signature locale}" >> "$JOURNAL"
    "$DEST" --origine >> "$JOURNAL" 2>&1

    rm -f "$PLIST"
    plutil -create xml1 "$PLIST"
    plutil -insert Label -string "$LABEL" "$PLIST"
    plutil -insert ProgramArguments -array "$PLIST"
    plutil -insert ProgramArguments -string "$DEST" -append "$PLIST"
    plutil -insert ProgramArguments -string "--service" -append "$PLIST"
    plutil -insert ProgramArguments -string "$CONFIG" -append "$PLIST"
    plutil -insert RunAtLoad -bool true "$PLIST"
    plutil -insert KeepAlive -bool true "$PLIST"
    plutil -insert ThrottleInterval -integer 10 "$PLIST"
    plutil -insert StandardOutPath -string "$JOURNAL" "$PLIST"
    plutil -insert StandardErrorPath -string "$JOURNAL" "$PLIST"
    chown root:wheel "$PLIST"
    chmod 644 "$PLIST"
    plutil -lint "$PLIST" >/dev/null

    launchctl bootstrap system "$PLIST"
    echo "$M_INSTALLE"
    ;;

  desinstaller)
    launchctl bootout "system/$LABEL" 2>/dev/null || true      # en s'arrêtant, il rend la main à macOS
    [ -x "$DEST" ] && "$DEST" --restaurer >> "$JOURNAL" 2>&1 || true
    rm -f "$PLIST" "$DEST"
    rm -f "$ORIGINE_DOSSIER/ventilateurs-origine.json"      # le reste du dossier appartient au paquet
    echo "$M_DESINSTALLE"
    ;;

  *)
    echo "$M_USAGE $0 installer BINAIRE CONFIG | desinstaller" >&2
    exit 2
    ;;
esac
