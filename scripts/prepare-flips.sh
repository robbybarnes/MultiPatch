#!/bin/sh
# Both Xcode targets build corrected copies. Keep the pinned submodule pristine.
set -eu
cd "$SRCROOT"
for file in flips.cpp libips.cpp libbps.cpp; do
    /usr/bin/patch -s -f -F 0 -o "$DERIVED_FILE_DIR/$file" "flips/$file" < "adapters/flips-patches/$file.patch"
done
