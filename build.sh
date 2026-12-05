#!/bin/bash
# Compila Nitidel y genera build/Nitidel.app (+ .zip).
#   ./build.sh             compila y empaqueta
#   ./build.sh --install   además lo copia a ~/Applications y lo abre
#   ./build.sh --notarize  además lo notariza con Apple, sin publicarlo
#   ./build.sh --release   además lo notariza y publica el .zip como Release en GitHub (v<CFBundleShortVersionString>)
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-}"
APP="build/Nitidel.app"
ZIP="build/Nitidel.zip"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
TAG="v$VERSION"

# Identidad de firma, por orden: SIGN_IDENTITY (nombre completo), Developer ID Application (la de distribución),
# Apple Development y, si no hay ninguna, ad hoc. Con una identidad estable el permiso de Grabación de pantalla
# sobrevive a las recompilaciones.
IDENTITIES=$(security find-identity -v -p codesigning)
find_identity() { awk -F'"' -v kind="$1" 'index($2, kind) == 1 {print $2; exit}' <<<"$IDENTITIES"; }
IDENTITY="${SIGN_IDENTITY:-$(find_identity "Developer ID Application")}"
IDENTITY="${IDENTITY:-$(find_identity "Apple Development")}"
NOTARY_PROFILE="${NOTARY_PROFILE:-nitidel-notary}"

if [[ "$MODE" == "--notarize" || "$MODE" == "--release" ]]; then
    # Apple solo notariza apps firmadas con Developer ID; se comprueba antes de compilar.
    [[ "$IDENTITY" == "Developer ID Application"* ]] \
        || { echo "Falta un certificado Developer ID Application en el llavero (ver «Firma y notarización» en el README)."; exit 1; }
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || { echo "Faltan las credenciales de notarización «$NOTARY_PROFILE» (ver «Firma y notarización» en el README)."; exit 1; }
fi
if [[ "$MODE" == "--release" ]]; then
    # El Release debe corresponder a un commit que ya esté en GitHub y a una versión nueva.
    [[ -z "$(git status --porcelain)" ]] || { echo "Hay cambios sin commitear."; exit 1; }
    git fetch -q origin
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "main no coincide con origin/main: haz push primero."; exit 1; }
    ! gh release view "$TAG" >/dev/null 2>&1 || { echo "$TAG ya existe: sube CFBundleShortVersionString en Resources/Info.plist."; exit 1; }
fi
swift build -c release
mkdir -p build
# El self-test (unión de capturas con scroll, OCR, ocultación y renderizado) frena la instalación si algo se rompió.
.build/release/Nitidel --selftest build/selftest > build/selftest.log 2>&1 \
    || { tail -30 build/selftest.log; echo "Self-test fallido: no se empaqueta."; exit 1; }
echo "Self-test OK"

if [[ ! -f build/AppIcon.icns ]]; then
    mkdir -p build/AppIcon.iconset
    swift scripts/make-icon.swift build/icon-1024.png
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
        sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Nitidel "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp build/AppIcon.icns "$APP/Contents/Resources/"

# La notarización exige el sello de tiempo de Apple; las demás firmas no lo llevan y así se compila sin conexión.
TIMESTAMP=--timestamp=none
if [[ "$IDENTITY" == "Developer ID Application"* ]]; then TIMESTAMP=--timestamp; fi
codesign --force --options runtime "$TIMESTAMP" --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Firmado con: ${IDENTITY:-ad hoc}"

make_zip() {
    rm -f "$ZIP"
    # Sin atributos extendidos: si no, `unzip` los extrae como archivos ._* y la firma deja de ser válida.
    ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
}
make_zip

if [[ "$MODE" == "--notarize" || "$MODE" == "--release" ]]; then
    # notarytool termina con éxito aunque Apple rechace la app: el veredicto está en el estado.
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait | tee build/notary.log
    grep -q "status: Accepted" build/notary.log \
        || { echo "Apple rechazó la notarización. Detalle: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE"; exit 1; }
    # El ticket va grapado dentro de la app para que se abra sin conexión; el .zip se rehace con él.
    xcrun stapler staple "$APP"
    make_zip
    spctl --assess --type execute "$APP"
    echo "Notarizado: Gatekeeper lo acepta"
fi
echo "Listo: $APP"

if [[ "$MODE" == "--install" ]]; then
    pkill -x Nitidel 2>/dev/null || true
    mkdir -p ~/Applications
    rm -rf ~/Applications/Nitidel.app
    cp -R "$APP" ~/Applications/
    open ~/Applications/Nitidel.app
    echo "Instalado en ~/Applications"
fi

if [[ "$MODE" == "--release" ]]; then
    PREV=$(git describe --tags --abbrev=0 2>/dev/null || true)
    NOTES=$(git log --no-merges --format="- %s" ${PREV:+"$PREV"..}HEAD)
    gh release create "$TAG" "$ZIP" --target main --title "Nitidel $VERSION" \
        --notes "$NOTES"$'\n\n'"Instalar: descomprime y mueve la app a Aplicaciones."
    git fetch -q --tags
    echo "Publicado $TAG"
fi
