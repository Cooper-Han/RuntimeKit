#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app="RuntimeKit.app/Contents"
mkdir -p "$app/Resources" "$app/MacOS" .build/cache
cp Resources/Runtime.icns "$app/Resources/"
cp Resources/Info.plist "$app/"
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$PWD/.build/cache" Sources/main.swift Sources/Catalog.swift -o "$app/MacOS/RuntimeKit"
codesign --force --sign - RuntimeKit.app
codesign --verify --deep --strict --verbose RuntimeKit.app
