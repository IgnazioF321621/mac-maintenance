#!/bin/bash
# Compila l'app e la impacchetta come "Pulizia Mac.app" (eseguito da GitHub Actions su un Mac).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

APP="build/Pulizia Mac.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacPulizia" "$APP/Contents/MacOS/MacPulizia"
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

# Firma "ad-hoc" (gratuita): necessaria sui Mac con chip Apple.
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"

(cd build && ditto -c -k --keepParent "Pulizia Mac.app" "PuliziaMac.zip")
echo "Creato build/PuliziaMac.zip"
