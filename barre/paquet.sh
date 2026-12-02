#!/bin/bash
# © 2026 J2D_dev. Tous droits réservés.
# Fabrique le paquet d'installation de Gardien (Mac Intel et puce Apple, macOS 14 et plus).
#   barre/paquet.sh [VERSION] [DOSSIER_DE_SORTIE]
set -euo pipefail
ICI="$(cd "$(dirname "$0")" && pwd)"
RACINE="$(dirname "$ICI")"                      # le dossier qui contient gardien.py
VERSION="${1:-$(sed -n 's/^VERSION = "\(.*\)".*/\1/p' "$RACINE/gardien.py")}"
SORTIE="${2:-$HOME/Desktop}"
TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT

CHARGE="$TRAVAIL/charge/Library/Application Support/Gardien/paquet"
mkdir -p "$CHARGE" "$TRAVAIL/charge/Applications" "$TRAVAIL/scripts" "$TRAVAIL/ressources"

# 1. l'app (universelle), posée par le paquet dans /Applications ; gardien.py est copié ensuite
#    dans le dossier de l'utilisateur par le script postinstall
GARDIEN_APP="$TRAVAIL/charge/Applications/Gardien.app" "$ICI/construire.sh" >/dev/null
cp "$RACINE/gardien.py" "$CHARGE/gardien.py"
cp "$ICI/ventilateurs-installer.sh" "$CHARGE/ventilateurs-installer.sh"

# 2. scripts et textes de l'installeur
cp "$ICI/paquet/preinstall" "$ICI/paquet/postinstall" "$TRAVAIL/scripts/"
chmod 755 "$TRAVAIL/scripts/"*
cp "$ICI/paquet/bienvenue.html" "$ICI/paquet/fin.html" "$TRAVAIL/ressources/"
cp "$RACINE/LICENSE" "$TRAVAIL/ressources/licence.txt"          # à accepter pendant l'installation
cp "$RACINE/LICENSE" "$CHARGE/LICENSE"

# 3. le composant : l'app ne doit pas être « déplacée » vers une copie existante ailleurs sur le disque
pkgbuild --analyze --root "$TRAVAIL/charge" "$TRAVAIL/composant.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool false "$TRAVAIL/composant.plist"
pkgbuild --root "$TRAVAIL/charge" --component-plist "$TRAVAIL/composant.plist" \
         --scripts "$TRAVAIL/scripts" --identifier local.gardien --version "$VERSION" \
         --install-location / "$TRAVAIL/Gardien-composant.pkg" >/dev/null

# 4. le paquet final, avec écran d'accueil et vérification de macOS 14
cat > "$TRAVAIL/distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Gardien $VERSION, par J2D_dev</title>
    <welcome file="bienvenue.html" mime-type="text/html"/>
    <license file="licence.txt" mime-type="text/plain"/>
    <conclusion file="fin.html" mime-type="text/html"/>
    <options customize="never" require-scripts="true" hostArchitectures="x86_64,arm64"/>
    <domains enable_localSystem="true"/>
    <allowed-os-versions><os-version min="14.0"/></allowed-os-versions>
    <choices-outline><line choice="gardien"/></choices-outline>
    <choice id="gardien" title="Gardien"><pkg-ref id="local.gardien"/></choice>
    <pkg-ref id="local.gardien" version="$VERSION" onConclusion="none">Gardien-composant.pkg</pkg-ref>
</installer-gui-script>
EOF
mkdir -p "$SORTIE"
productbuild --distribution "$TRAVAIL/distribution.xml" --resources "$TRAVAIL/ressources" \
             --package-path "$TRAVAIL" "$SORTIE/Gardien-$VERSION.pkg" >/dev/null
# empreinte SHA-256, vérifiable par celui qui reçoit le paquet : shasum -a 256 -c Gardien-$VERSION.pkg.sha256
( cd "$SORTIE" && shasum -a 256 "Gardien-$VERSION.pkg" > "Gardien-$VERSION.pkg.sha256" )
echo "Paquet : $SORTIE/Gardien-$VERSION.pkg"
echo "SHA-256 : $(cut -d' ' -f1 "$SORTIE/Gardien-$VERSION.pkg.sha256")"
echo "App signée par : $(codesign -dvv "$TRAVAIL/charge/Applications/Gardien.app" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
