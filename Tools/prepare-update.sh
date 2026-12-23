#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
info=RuntimeKit.app/Contents/Info.plist
tools="${SPARKLE_ROOT:-$PWD/.build/Sparkle}/bin"
readkey() { plutil -extract "$1" raw "$info"; }
version=$(readkey CFBundleShortVersionString)
build=$(readkey CFBundleVersion)
account=$(readkey CFBundleIdentifier)
out="$PWD/.build/updates/$version-$build"
codesign --verify --deep --strict RuntimeKit.app
codesign -dvv RuntimeKit.app 2>&1 | grep 'Authority=Developer ID Application' >/dev/null
test "$("$tools/generate_keys" --account "$account" -p)" = "$(readkey SUPublicEDKey)"
mkdir -p .build/updates
mkdir "$out"
zip="$out/RuntimeKit-$version.zip"
ditto -c -k --sequesterRsrc --keepParent RuntimeKit.app "$zip"
"$tools/generate_appcast" --account "$account" --download-url-prefix "https://github.com/Cooper-Han/RuntimeKit/releases/download/v$version/" "$out"
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$out/appcast.xml")
test -n "$signature"
"$tools/sign_update" --account "$account" --verify "$zip" "$signature"
"$tools/sign_update" --account "$account" --verify "$out/appcast.xml"
echo "$out"
