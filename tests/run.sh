#!/bin/bash
# Off-device detector check. Needs Xcode CLI tools; no app bundle involved.
set -e
cd "$(dirname "$0")/.."
OUT=build/tests
rm -rf "$OUT"; mkdir -p "$OUT"
cp Resources/*.json "$OUT/"   # Bundle.main resolves resources next to a bare binary
swiftc -O Sources/LanguageDetector.swift Sources/LanguagePlausibility.swift \
       Sources/LayoutMappings.swift Sources/ClipboardKeeper.swift tests/main.swift -o "$OUT/detector_tests"
"$OUT/detector_tests" tests
