#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/cache
dir=$(mktemp -d "$PWD/.build/tests.XXXXXXXX")
./Tools/render-header.sh "$dir"
cp Tests/{mock,fake-xcode,fake-direct,replay} "$dir/"
mkdir "$dir/sample.exportedBundle"
for test in TEST UITEST; do
    xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$PWD/.build/cache" -D "$test" Sources/main.swift Sources/Catalog.swift -o "$dir/$test"
done
"$dir/TEST" "$dir" "$dir/sample.exportedBundle"
"$dir/UITEST" "$dir"
