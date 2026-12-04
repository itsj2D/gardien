#!/bin/bash
# © 2026 itsj2D. Tous droits réservés.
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
# textes de l'installeur en français et en anglais : il s'affiche dans la langue du Mac (anglais si ce
# n'est pas le français), et Localizable.strings donne aussi la langue de Gardien cochée d'avance
for L in fr en; do
    R="$TRAVAIL/ressources/$L.lproj"
    mkdir -p "$R"
    cp "$ICI/paquet/$L.lproj/bienvenue.html" "$ICI/paquet/$L.lproj/fin.html" "$R/"
    sed "s/@VERSION@/$VERSION/g" "$ICI/paquet/$L.lproj/Localizable.strings" \
        | iconv -f UTF-8 -t UTF-16 > "$R/Localizable.strings"
done
cp "$RACINE/LICENSE" "$TRAVAIL/ressources/fr.lproj/licence.txt"     # à accepter pendant l'installation
cp "$RACINE/LICENSE.en" "$TRAVAIL/ressources/en.lproj/licence.txt"  # traduction ; le texte français fait foi
cp "$RACINE/LICENSE" "$CHARGE/LICENSE"
cp "$RACINE/LICENSE.en" "$CHARGE/LICENSE.en"

# 3. le composant : l'app ne doit pas être « déplacée » vers une copie existante ailleurs sur le disque
pkgbuild --analyze --root "$TRAVAIL/charge" "$TRAVAIL/composant.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool false "$TRAVAIL/composant.plist"
pkgbuild --root "$TRAVAIL/charge" --component-plist "$TRAVAIL/composant.plist" \
         --scripts "$TRAVAIL/scripts" --identifier local.gardien --version "$VERSION" \
         --install-location / "$TRAVAIL/Gardien-composant.pkg" >/dev/null

# 4. la langue de Gardien : un petit paquet sans fichiers par langue, dont le script l'enregistre dans
#    config.json (paquet/langue-postinstall). Un seul des deux est coché, et installé.
for L in fr en; do
    mkdir -p "$TRAVAIL/langue-$L"
    sed "s/@LANGUE@/$L/g" "$ICI/paquet/langue-postinstall" > "$TRAVAIL/langue-$L/postinstall"
    chmod 755 "$TRAVAIL/langue-$L/postinstall"
    pkgbuild --nopayload --scripts "$TRAVAIL/langue-$L" --identifier "local.gardien.langue.$L" \
             --version "$VERSION" "$TRAVAIL/Gardien-langue-$L.pkg" >/dev/null
done

# 5. le paquet final, avec écran d'accueil, licence, vérification de macOS 14, et le choix de la langue à
#    l'étape « Type d'installation » (affichée d'office : customize="always"). Les paquets s'installent dans
#    l'ordre de choices-outline : Gardien d'abord, la langue ensuite. Le script garde les deux cases
#    exclusives (cocher l'une décoche l'autre) ; au départ, c'est la langue de l'installeur qui est cochée.
cat > "$TRAVAIL/distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>TITRE</title>
    <welcome file="bienvenue.html" mime-type="text/html"/>
    <license file="licence.txt" mime-type="text/plain"/>
    <conclusion file="fin.html" mime-type="text/html"/>
    <options customize="always" require-scripts="true" hostArchitectures="x86_64,arm64"/>
    <domains enable_localSystem="true"/>
    <allowed-os-versions><os-version min="14.0"/></allowed-os-versions>
    <script><![CDATA[
var langue = null, dernier = null;
function depart(id) {
    if (langue === null) {
        langue = system.localizedString('LANGUE') == 'fr' ? 'fr' : 'en';
        dernier = {fr: langue == 'fr', en: langue == 'en'};
    }
    return langue == id;
}
function choix(id) {
    if (langue === null) depart(id);
    var fr = choices['langue.fr'].selected, en = choices['langue.en'].selected;
    if (fr != dernier.fr) langue = fr ? 'fr' : 'en';
    else if (en != dernier.en) langue = en ? 'en' : 'fr';
    dernier = {fr: langue == 'fr', en: langue == 'en'};
    return langue == id;
}
    ]]></script>
    <choices-outline>
        <line choice="gardien"/>
        <line choice="langue"><line choice="langue.fr"/><line choice="langue.en"/></line>
    </choices-outline>
    <choice id="gardien" title="Gardien" description="GARDIEN_DESCRIPTION" enabled="false" selected="true">
        <pkg-ref id="local.gardien"/>
    </choice>
    <choice id="langue" title="LANGUE_TITRE" description="LANGUE_DESCRIPTION"/>
    <choice id="langue.fr" title="Français" description="FR_DESCRIPTION"
            start_selected="depart('fr')" selected="choix('fr')"><pkg-ref id="local.gardien.langue.fr"/></choice>
    <choice id="langue.en" title="English" description="EN_DESCRIPTION"
            start_selected="depart('en')" selected="choix('en')"><pkg-ref id="local.gardien.langue.en"/></choice>
    <pkg-ref id="local.gardien" version="$VERSION" onConclusion="none">Gardien-composant.pkg</pkg-ref>
    <pkg-ref id="local.gardien.langue.fr" version="$VERSION" onConclusion="none">Gardien-langue-fr.pkg</pkg-ref>
    <pkg-ref id="local.gardien.langue.en" version="$VERSION" onConclusion="none">Gardien-langue-en.pkg</pkg-ref>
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
