#!/bin/zsh
# Проверяет логику подсказок, уведомлений и защиту системных процессов.
set -euo pipefail
cd "${0:A:h}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
clang -Os -target arm64-apple-macos26.0 -c Sources/Sensors.c -o "$TMP/s.o"
swiftc -Onone -target arm64-apple-macos26.0 -import-objc-header Sources/Sensors.h $(ls Sources/*.swift | grep -v App.swift) Tests/main.swift "$TMP/s.o" -framework IOKit -lIOReport -o "$TMP/t" 2>&1 | grep error: || true
"$TMP/t"
