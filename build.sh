#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
arch="$(uname -m)"
app="build/LocalLLMBar.app"
archive="build/LocalLLMBar-macOS-$arch.zip"

mkdir -p build
staging="$(mktemp -d build/.stage.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/LocalLLMBar.app"
mkdir -p "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/Info.plist"

xcrun swiftc -swift-version 6 -O -target "$arch-apple-macosx13.0" \
    Sources/LocalLLMBarCore/*.swift Sources/LocalLLMBar/*.swift \
    -o "$bundle/Contents/MacOS/LocalLLMBar"

codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto -c -k --keepParent "$bundle" "$staging/archive.zip"

rm -rf "$app"
mv "$bundle" "$app"
mv -f "$staging/archive.zip" "$archive"
printf 'Built %s\n' "$archive"
