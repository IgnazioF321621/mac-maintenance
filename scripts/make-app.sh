#!/bin/bash
# Compila l'app e la impacchetta come "Neatnik.app" (eseguito da GitHub Actions su un Mac).
set -euo pipefail
cd "$(dirname "$0")/.."

# Libreria Foto: niente download da iCloud, e l'unica modifica ammessa è l'eliminazione in PhotoDelete.swift.
if grep -rnE 'isNetworkAccessAllowed *= *true|PHContentEditing' Sources \
   || grep -rnE 'performChanges|ChangeRequest' Sources --exclude=PhotoDelete.swift \
   || grep -nE 'ChangeRequest' Sources/MacPulizia/PhotoDelete.swift | grep -v 'PHAssetChangeRequest\.deleteAssets('; then
  echo "ERRORE: il codice potrebbe modificare la libreria Foto o scaricare da iCloud"
  exit 1
fi

# App Mail: solo MailMover.swift le parla, e sa solo elencare, creare cartelle e spostare. Mai eliminare o inviare.
if grep -rnE 'osascript|NSAppleScript|tell application' Sources --exclude=MailMover.swift \
   || grep -nwE 'delete|send|outgoing message|do shell script|set source|trash mailbox' Sources/MacPulizia/MailMover.swift; then
  echo "ERRORE: il codice potrebbe eliminare o inviare mail"
  exit 1
fi

swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

APP="build/Neatnik.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacPulizia" "$APP/Contents/MacOS/MacPulizia"
echo "Architetture: $(lipo -archs "$APP/Contents/MacOS/MacPulizia")"
lipo -archs "$APP/Contents/MacOS/MacPulizia" | grep -q arm64 || { echo "ERRORE: manca la versione per Mac M1"; exit 1; }
cp Support/Info.plist "$APP/Contents/Info.plist"
# Icona: dal disegno 1024×1024 si generano tutte le misure richieste da macOS.
if [ -f Support/AppIcon-1024.png ]; then
  ICONSET="build/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Support/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}.png" > /dev/null
    d=$((s * 2))
    sips -z $d $d Support/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" > /dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

./scripts/sign-app.sh "$APP"

(cd build && ditto -c -k --keepParent "Neatnik.app" "Neatnik.zip")
echo "Creato build/Neatnik.zip"
