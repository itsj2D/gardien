#!/bin/bash
# © 2026 itsj2D. Tous droits réservés.
# Construit l'app Gardien (icône de la barre des menus) : /Applications/Gardien.app
# (GARDIEN_APP=/autre/chemin.app pour la construire ailleurs, ex. dans un paquet)
# Il suffit des outils de ligne de commande d'Apple (xcode-select --install).
# Écrite en Objective-C : le compilateur Swift des outils 16.2 a un bug
# (« redefinition of module 'SwiftBridging' ») qui empêche d'utiliser AppKit sans droits admin.
set -euo pipefail
ICI="$(cd "$(dirname "$0")" && pwd)"
APP="${GARDIEN_APP:-/Applications/Gardien.app}"
# une seule app pour les Mac Intel et les Mac à puce Apple
ARCHS="-arch x86_64 -arch arm64"

RACINE="$(dirname "$ICI")"
VERSION="$(sed -n 's/^VERSION = "\(.*\)".*/\1/p' "$RACINE/gardien.py")"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ICI/Info.plist" "$APP/Contents/Info.plist"
cp "$ICI/Gardien.icns" "$APP/Contents/Resources/Gardien.icns"   # logo : barre/logo.svg
cp "$RACINE/LICENSE" "$APP/Contents/Resources/LICENSE.txt"
cp "$RACINE/LICENSE.en" "$APP/Contents/Resources/LICENSE.en.txt"     # traduction ; le texte français fait foi
# textes anglais : signale les oublis (sans bloquer la construction)
/usr/bin/python3 "$ICI/verifier-textes.py" || echo "Attention : des textes ne sont pas traduits (voir ci-dessus)." >&2
# version (lue dans gardien.py) et empreintes SHA-256 des scripts livrés avec cette app : l'app vérifie
# ainsi que ~/.gardien/gardien.py n'a pas été modifié. Info.plist est scellé par la signature.
P="$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$P"
plutil -replace CFBundleVersion -string "$(echo "$VERSION" | tr -d .)" "$P"
plutil -replace GardienEmpreintes -json "{\"gardien.py\": \"$(shasum -a 256 "$RACINE/gardien.py" | cut -d' ' -f1)\",
    \"ventilateurs-installer.sh\": \"$(shasum -a 256 "$ICI/ventilateurs-installer.sh" | cut -d' ' -f1)\"}" "$P"
xcrun clang $ARCHS -O2 -fobjc-arc -mmacosx-version-min=14.0 -Wall -Wno-unused-parameter \
    -framework Cocoa -framework IOKit -framework UniformTypeIdentifiers -framework UserNotifications -framework Security \
    -o "$APP/Contents/MacOS/GardienBarre" "$ICI/GardienBarre.m" "$ICI/Gestionnaire.m" "$ICI/Langue.m"
# programme d'aide des ventilateurs (installé à part, en root : gardien ventilateurs installer)
xcrun clang $ARCHS -O2 -fobjc-arc -mmacosx-version-min=14.0 -Wall \
    -framework Foundation -framework IOKit \
    -o "$APP/Contents/MacOS/GardienVentilateurs" "$ICI/GardienVentilateurs.m"
# signature itsj2D (barre/signature.sh creer, une fois par Mac) ; sinon signature locale « ad hoc »
"$ICI/signature.sh" signer --identifier local.gardien.ventilateurs "$APP/Contents/MacOS/GardienVentilateurs" 2>/dev/null
"$ICI/signature.sh" signer "$APP" 2>/dev/null
codesign --verify --deep --strict "$APP"
echo "Construit : $APP (version $VERSION, signée $(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true))"
echo "Pour l'afficher (et la relancer à chaque ouverture de session) : gardien barre activer"
