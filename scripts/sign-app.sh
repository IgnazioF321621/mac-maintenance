#!/bin/bash
# Firma l'app indicata (uso: scripts/sign-app.sh percorso/Neatnik.app).
set -euo pipefail
APP="$1"
TMPDIR_FIRMA="$(mktemp -d)"
# Firma. Se c'è il certificato fisso di Neatnik (segreto NEATNIK_CERT del repository, file .p12 in base64),
# l'app è firmata sempre con lo stesso certificato: così macOS riconosce gli aggiornamenti come la stessa app
# e l'«Accesso completo al disco» non va ridato a ogni versione. Senza certificato: firma "ad-hoc" (cambia a ogni build).
SIGN_ID="-"
if [ -n "${NEATNIK_CERT:-}" ]; then
  KC="$TMPDIR_FIRMA/firma.keychain-db"
  KCPASS="neatnik-ci"
  echo "$NEATNIK_CERT" | base64 --decode > "$TMPDIR_FIRMA/firma.p12"
  security create-keychain -p "$KCPASS" "$KC"
  security set-keychain-settings "$KC"
  security unlock-keychain -p "$KCPASS" "$KC"
  if security import "$TMPDIR_FIRMA/firma.p12" -k "$KC" -P "${NEATNIK_CERT_PASSWORD:-neatnik}" -T /usr/bin/codesign \
     && security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCPASS" "$KC" > /dev/null; then
    security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
    SIGN_ID="Neatnik (Ignazio)"
    echo "Firma con il certificato fisso «${SIGN_ID}»"
  else
    echo "ATTENZIONE: certificato non importato, uso la firma ad-hoc"
  fi
  rm -f "$TMPDIR_FIRMA/firma.p12"
else
  echo "Nessun certificato fisso (segreto NEATNIK_CERT): firma ad-hoc"
fi
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --deep --sign - "$APP"
elif ! codesign --force --deep --sign "$SIGN_ID" --keychain "$KC" "$APP"; then
  echo "ATTENZIONE: firma con il certificato fisso non riuscita, uso la firma ad-hoc"
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --verbose "$APP"
echo "Requisito di firma (deve restare uguale tra le versioni):"
codesign -d -r- "$APP" 2>&1 | grep designated || true

