#!/bin/zsh
# Собирает Baseline.app рядом со скриптом. Нужны только Command Line Tools.
set -euo pipefail
cd "${0:A:h}"
APP=Baseline.app; TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
TARGET=arm64-apple-macos26.0
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TMP/AppIcon.iconset"
clang -Os -Wall -target $TARGET -c Sources/Sensors.c -o "$TMP/Sensors.o"
swiftc Tools/icon.swift -o "$TMP/icon" & ICON=$!   # иконка собирается параллельно
swiftc -O -wmo -parse-as-library -target $TARGET -import-objc-header Sources/Sensors.h Sources/*.swift "$TMP/Sensors.o" \
  -framework IOKit -lIOReport -Xlinker -dead_strip -o "$APP/Contents/MacOS/Baseline"
strip -x "$APP/Contents/MacOS/Baseline"
wait $ICON; "$TMP/icon" "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.defloyder.baseline</string>
<key>CFBundleName</key><string>Baseline</string>
<key>CFBundleExecutable</key><string>Baseline</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>3.0</string>
<key>CFBundleVersion</key><string>11</string>
<key>CFBundleDevelopmentRegion</key><string>ru</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
cp Tools/Licenses-Glisse.md "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Готово: $PWD/$APP ($(du -sh "$APP" | cut -f1))"
