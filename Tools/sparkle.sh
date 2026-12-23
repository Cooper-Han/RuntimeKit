#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
archive=.build/Sparkle-2.10.1.zip
expected=4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a
verify() { echo "$expected  $1" | shasum -a 256 -c -; }
if [[ ! -s "$archive" ]] || ! verify "$archive"; then
  curl --http1.1 --fail --location --retry 3 --retry-all-errors --connect-timeout 20 --max-time 1200 \
    https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip -o "$archive.tmp"
  verify "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
ditto -x -k "$archive" .build/Sparkle
