#!/bin/zsh
# Собирает Baseline.dmg: один файл, который можно отправить друзьям.
set -euo pipefail
cd "${0:A:h}"
zsh build.sh
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ditto Baseline.app "$TMP/Baseline.app"
ln -s /Applications "$TMP/Applications"
cp Tools/*.txt "$TMP/"
hdiutil create -quiet -ov -volname Baseline -srcfolder "$TMP" -fs HFS+ -format UDZO -imagekey zlib-level=9 Baseline.dmg
echo "Готово: $PWD/Baseline.dmg ($(du -h Baseline.dmg | cut -f1))"
