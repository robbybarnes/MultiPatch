#!/bin/bash
set -euo pipefail
derived=$1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Use the release app's objects, replacing only its entry point.
objects="$derived/Build/Intermediates.noindex/MultiPatch.build/Release/MultiPatcher.build/Objects-normal/$(uname -m)"
grep -v '/main.o$' "$objects/MultiPatch.LinkFileList" > "$tmp/objects"
xcrun clang -fobjc-arc -I. tests/test_app.m -Wl,-filelist,"$tmp/objects" \
    -lc++ -lbz2 -llzma -framework QuartzCore -framework Cocoa -framework UniformTypeIdentifiers -o "$tmp/test_app"
(cd "$tmp" && ./test_app "$derived/Build/Products/Release/MultiPatch.app")
