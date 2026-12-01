#!/bin/bash
# Baut Stoppuhr.app aus Stoppuhr.swift
# Voraussetzung: Xcode Command Line Tools  (xcode-select --install)
set -e
cd "$(dirname "$0")"

APP="Stoppuhr.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

echo "Kompiliere …"
swiftc -parse-as-library -O Stoppuhr.swift -o "$APP/Contents/MacOS/Stoppuhr"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>        <string>Stoppuhr</string>
    <key>CFBundleIdentifier</key>        <string>de.julian.stoppuhr</string>
    <key>CFBundleName</key>              <string>Stoppuhr</string>
    <key>CFBundleDisplayName</key>       <string>Stoppuhr</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key>           <string>1</string>
    <key>LSMinimumSystemVersion</key>    <string>12.0</string>
    <key>NSHighResolutionCapable</key>   <true/>
</dict>
</plist>
EOF

# Ad-hoc-Signatur (nur lokal, reicht zum Starten auf dem eigenen Mac)
codesign --force --sign - "$APP"

echo "Fertig: $(pwd)/$APP"
echo "Starten mit: open $APP   (oder in den Programme-Ordner ziehen)"
