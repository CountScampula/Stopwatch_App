#!/bin/bash
# Baut Stoppuhr.app (Universal: Apple Silicon + Intel) mit eingebettetem Sparkle.
#
#   ./build.sh            → Entwicklungs-Build (Version 0.0.0)
#   ./build.sh 1.2.0      → Build mit Version 1.2.0
#   ./build.sh 1.2.0 dmg  → zusätzlich Stoppuhr.dmg erzeugen
#
# Voraussetzung: Xcode Command Line Tools  (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-0.0.0}"
MAKE_DMG="${2:-}"

APP_NAME="Stoppuhr"
BUNDLE_ID="io.github.countscampula.stoppuhr"
MIN_MACOS="12.0"
SPARKLE_VERSION="2.10.1"
FEED_URL="https://github.com/CountScampula/Stopwatch_App/releases/latest/download/appcast.xml"
SPARKLE_PUBLIC_KEY="BiqfLEMraOi1J6X/EIh81e+SNfXrePjGYTV0NHlNQhA="

VENDOR="vendor/Sparkle-$SPARKLE_VERSION"
BUILD="build"
APP="$APP_NAME.app"

# --- Sparkle besorgen (einmalig) ---------------------------------------------
if [ ! -d "$VENDOR/Sparkle.framework" ]; then
    echo "Lade Sparkle $SPARKLE_VERSION …"
    mkdir -p "$VENDOR"
    curl -fL --progress-bar -o "$VENDOR/sparkle.tar.xz" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
    tar -xf "$VENDOR/sparkle.tar.xz" -C "$VENDOR"
    rm "$VENDOR/sparkle.tar.xz"
fi

# --- Kompilieren (arm64 + x86_64) --------------------------------------------
rm -rf "$BUILD" "$APP"
mkdir -p "$BUILD"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

for ARCH in arm64 x86_64; do
    echo "Kompiliere für $ARCH …"
    xcrun swiftc -parse-as-library -O \
        -sdk "$SDK" \
        -target "$ARCH-apple-macos$MIN_MACOS" \
        -F "$VENDOR" -framework Sparkle \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        Stoppuhr.swift -o "$BUILD/$APP_NAME-$ARCH"
done

# --- App-Bundle zusammenbauen -------------------------------------------------
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/$APP_NAME" "$BUILD/$APP_NAME-arm64" "$BUILD/$APP_NAME-x86_64"
ditto "$VENDOR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# App-Symbol aus assets/AppIcon.png (1024×1024) erzeugen
if [ -f assets/AppIcon.png ]; then
    ICONSET="$BUILD/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for SIZE in 16 32 128 256 512; do
        sips -z $SIZE $SIZE assets/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
        DOUBLE=$((SIZE * 2))
        sips -z $DOUBLE $DOUBLE assets/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>         <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>         <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>               <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>        <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>           <string>AppIcon</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>$VERSION</string>
    <key>CFBundleVersion</key>            <string>$VERSION</string>
    <key>CFBundleDevelopmentRegion</key>  <string>de</string>
    <key>LSMinimumSystemVersion</key>     <string>$MIN_MACOS</string>
    <key>NSHighResolutionCapable</key>    <true/>
    <key>NSHumanReadableCopyright</key>   <string>© CountScampula</string>

    <!-- Sparkle -->
    <key>SUFeedURL</key>                  <string>$FEED_URL</string>
    <key>SUPublicEDKey</key>              <string>$SPARKLE_PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key>    <true/>
    <key>SUScheduledCheckInterval</key>   <integer>86400</integer>
</dict>
</plist>
EOF

# Ad-hoc-Signatur (ohne Apple-Entwicklerkonto)
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Fertig: $(pwd)/$APP  (Version $VERSION)"

# --- Optional: DMG ------------------------------------------------------------
if [ "$MAKE_DMG" = "dmg" ]; then
    rm -rf "$BUILD/dmg" "$APP_NAME.dmg"
    mkdir -p "$BUILD/dmg"
    ditto "$APP" "$BUILD/dmg/$APP"
    ln -s /Applications "$BUILD/dmg/Programme"
    hdiutil create -volname "$APP_NAME" -srcfolder "$BUILD/dmg" -ov -format UDZO "$APP_NAME.dmg"
    echo "DMG: $(pwd)/$APP_NAME.dmg"
fi
