#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app="RuntimeKit.app/Contents"
mkdir -p "$app/Resources" "$app/MacOS" "$app/Frameworks" .build/cache
if [[ -z "${SPARKLE_ROOT:-}" ]]; then
  ./Tools/sparkle.sh
  SPARKLE_ROOT="$PWD/.build/Sparkle"
fi
src="$SPARKLE_ROOT/Sparkle.xcframework/macos-arm64_x86_64"
fw="$app/Frameworks/Sparkle.framework"
ditto "$src/Sparkle.framework" "$fw"
cp "$SPARKLE_ROOT/LICENSE" "$app/Resources/Sparkle-LICENSE.txt"
# Compile layered icons for macOS 26+ and keep the full legacy ICNS for older systems.
icon=$(plutil -extract CFBundleIconName raw Resources/Info.plist)
minOS=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
mkdir -p .build/icons
xcrun actool "$PWD/Resources/$icon.icon" --compile "$PWD/.build/icons" --platform macosx \
  --minimum-deployment-target "$minOS" --target-device mac --app-icon "$icon" \
  --output-partial-info-plist "$PWD/.build/icons.plist" --output-format human-readable-text --warnings --errors
cp .build/icons/Assets.car "Resources/$icon.icns" "$app/Resources/"
./Tools/render-header.sh "$app/Resources"
cp Resources/Info.plist "$app/"
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$PWD/.build/cache" -F "$src" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks Sources/main.swift Sources/Catalog.swift -o "$app/MacOS/RuntimeKit"
identity="${SIGN_IDENTITY:--}"
flags=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then flags+=(--options runtime --timestamp); fi
base="$fw/Versions/B"
for part in "$base"/XPCServices/*.xpc "$base/Autoupdate" "$base/Updater.app" "$fw" RuntimeKit.app; do
  codesign "${flags[@]}" "$part"
done
codesign --verify --deep --strict --verbose RuntimeKit.app
