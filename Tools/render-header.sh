#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
# The macOS rendition exported by Icon Composer has no outer Dock margins.
for appearance in Default Dark; do
  "$tool" "$root/Resources/Runtime.icon" --export-image --platform macOS \
    --rendition "$appearance" --width 128 --height 128 --scale 2 \
    --output-file "$out/RuntimeHeader-$appearance.png"
done
