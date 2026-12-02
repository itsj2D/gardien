#!/bin/bash
# © 2026 J2D_dev. Tous droits réservés.
# Identité de signature « J2D_dev » (certificat auto-signé de signature de code), créée une fois par Mac.
#   barre/signature.sh creer     crée l'identité si elle n'existe pas encore
#   barre/signature.sh signer CHEMIN...   signe avec J2D_dev (ou, faute d'identité, signature locale « ad hoc »)
#   barre/signature.sh empreinte affiche l'empreinte SHA-256 du certificat
#
# La clé privée est rangée dans un trousseau à part, hors du dossier des sources (à ne jamais publier) :
#   ~/Library/Application Support/J2D_dev/signature/J2D_dev.keychain-db
# Son mot de passe, tiré au hasard, est gardé dans le trousseau de session (élément « Gardien signature J2D_dev »).
# Ce n'est pas un certificat Apple (Developer ID) : il prouve que l'app n'a pas été modifiée depuis sa
# signature, et garde les autorisations de macOS d'une version à l'autre, mais ne supprime pas l'avertissement
# « développeur non identifié » à la première ouverture sur un autre Mac.
set -euo pipefail
NOM="J2D_dev"
DOSSIER_SIG="$HOME/Library/Application Support/J2D_dev/signature"
TROUSSEAU="$DOSSIER_SIG/J2D_dev.keychain-db"
SERVICE="Gardien signature J2D_dev"

mot_de_passe() { security find-generic-password -a "$NOM" -s "$SERVICE" -w 2>/dev/null; }
disponible() { [ -f "$TROUSSEAU" ] && mot_de_passe >/dev/null; }

creer() {
    if disponible; then echo "Identité $NOM déjà présente."; return 0; fi
    mkdir -p "$DOSSIER_SIG"; chmod 700 "$DOSSIER_SIG"
    local tmp; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
    local mdp mdp12; mdp="$(openssl rand -hex 24)"; mdp12="$(openssl rand -hex 16)"
    cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NOM
O = $NOM
OU = Gardien
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
    openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 -config "$tmp/cert.cnf" \
        -keyout "$tmp/cle.pem" -out "$tmp/cert.pem" 2>/dev/null
    openssl pkcs12 -export -inkey "$tmp/cle.pem" -in "$tmp/cert.pem" -name "$NOM" -passout "pass:$mdp12" -out "$tmp/id.p12" 2>/dev/null
    rm -f "$TROUSSEAU"
    security create-keychain -p "$mdp" "$TROUSSEAU"
    security set-keychain-settings "$TROUSSEAU"                    # pas de verrouillage automatique
    security unlock-keychain -p "$mdp" "$TROUSSEAU"
    security import "$tmp/id.p12" -k "$TROUSSEAU" -P "$mdp12" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$mdp" "$TROUSSEAU" >/dev/null
    security add-generic-password -U -a "$NOM" -s "$SERVICE" -w "$mdp" -T /usr/bin/security
    chmod 600 "$TROUSSEAU"
    echo "Identité $NOM créée (valable 10 ans)."
    empreinte
}

empreinte() {
    security find-certificate -c "$NOM" -p "$TROUSSEAU" | openssl x509 -noout -fingerprint -sha256 | sed 's/.*=//'
}

# codesign ne trouve l'identité que dans la liste de recherche des trousseaux : on l'y ajoute le temps de
# signer, puis la liste d'origine est toujours rétablie (même en cas d'erreur).
signer() {
    if ! disponible; then codesign --force --sign - "$@"; return; fi
    security unlock-keychain -p "$(mot_de_passe)" "$TROUSSEAU"
    local avant=()
    while IFS= read -r k; do k="${k#*\"}"; avant+=("${k%\"*}"); done < <(security list-keychains -d user)
    trap 'security list-keychains -d user -s "${avant[@]}"' RETURN
    security list-keychains -d user -s "${avant[@]}" "$TROUSSEAU"
    codesign --force --sign "$NOM" --keychain "$TROUSSEAU" --timestamp=none "$@"
}

case "${1:-}" in
    creer) creer ;;
    signer) shift; signer "$@" ;;
    empreinte) empreinte ;;
    disponible) disponible ;;
    *) echo "usage : $0 creer | signer CHEMIN... | empreinte | disponible" >&2; exit 2 ;;
esac
