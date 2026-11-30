#!/bin/bash
# Compila SimpleGit y arma build/SimpleGit.app (no hace falta Xcode, alcanza con las Command Line Tools).
#   scripts/build-app.sh            → release
#   CONFIG=debug scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
APP="build/SimpleGit.app"

# El SDK de macOS 27 declara @State como macro y su plugin solo viene con Xcode.
# Sin Xcode se compila contra el SDK 26 (la app corre igual en macOS 27).
if [[ -z "${SDKROOT:-}" ]] && ! xcode-select -p 2>/dev/null | grep -q "\.app/"; then
    for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk \
               /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk; do
        if [[ -d "$sdk" ]]; then export SDKROOT="$sdk"; break; fi
    done
fi

if [[ ! -f Resources/AppIcon.icns ]]; then
    scripts/make-icns.sh
fi

echo "→ Compilando ($CONFIG)…"
swift build -c "$CONFIG" --product SimpleGit
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "→ Armando $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SimpleGit" "$APP/Contents/MacOS/SimpleGit"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Número de build = cantidad de commits (se ve en «Acerca de SimpleGit»).
if BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null)"; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Firma: con el certificado local si está (scripts/make-signing-cert.sh, o `make cert`), así
# macOS reconoce cada build como la misma app y no vuelve a pedir permiso para el Escritorio.
# Si no está, firma «ad hoc»: corre igual, pero cada build pide los permisos de nuevo.
SIGN_NAME="SimpleGit (firma local)"
IDENTITY="$(security find-certificate -c "$SIGN_NAME" -Z 2>/dev/null | awk '/^SHA-1 hash:/ { print $3; exit }')"
if [[ -n "$IDENTITY" ]]; then
    codesign --force --sign "$IDENTITY" --timestamp=none "$APP" >/dev/null
    echo "✓ Listo: $APP (firmada con «$SIGN_NAME»)"
else
    codesign --force --sign - --timestamp=none "$APP" >/dev/null
    echo "✓ Listo: $APP (firma ad hoc; con \`make cert\` macOS deja de pedir permisos en cada build)"
fi
