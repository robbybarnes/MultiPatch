#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
derived_data="${DERIVED_DATA_DIR:-$PWD/build}"
mkdir -p "$derived_data"
derived_data=$(cd "$derived_data" && pwd)
xz_include="${XZ_INCLUDE_DIR:-}"
if [[ -z "$xz_include" ]]; then
    prefix=
    if command -v brew >/dev/null; then
        prefix=$(brew --prefix xz 2>/dev/null) || prefix=
    fi
    for candidate in "${prefix:+$prefix/include}" /opt/homebrew/opt/xz/include /usr/local/opt/xz/include; do
        if [[ -f "$candidate/lzma.h" ]]; then xz_include=$candidate; break; fi
    done
fi
if [[ -z "$xz_include" || ! -f "$xz_include/lzma.h" ]]; then
    echo 'Install xz with Homebrew or set XZ_INCLUDE_DIR to its include directory.' >&2
    exit 1
fi
products="$derived_data/Build/Products"
# Retain the complete build output. Also split out unique dependency diagnostics for CI.
dependency_log="$derived_data/dependency-warnings.txt"
app_log="$derived_data/application-warnings.txt"
: > "$dependency_log"
: > "$app_log"
xcodebuild -project MultiPatch.xcodeproj -alltargets -configuration Release \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO XZ_INCLUDE_DIR="$xz_include" \
    SYMROOT="$products" OBJROOT="$derived_data/Build/Intermediates.noindex" CODE_SIGNING_ALLOWED=NO build 2>&1 |
    awk -v deps="$dependency_log" -v app="$app_log" '
        { print }
        /: warning: / {
            # Each target compiles its own copy of the same patched source.
            key = $0
            sub(/^.*\/DerivedSources\//, "DerivedSources/", key)
            if (seen[key]++) next
            if ($0 ~ /\/(flips|xdelta)\/|\/DerivedSources\/(flips|libbps|libips)\.cpp:/) print > deps
            else print > app
        }'
echo "Unique compiler warnings in this build"
wc -l "$app_log" "$dependency_log"
for binary in "$products/Release/cmdMultiPatch" "$products/Release/MultiPatch.app/Contents/MacOS/MultiPatch"; do
    xcrun lipo "$binary" -verify_arch arm64
    xcrun lipo "$binary" -verify_arch x86_64
    libraries=$(otool -L "$binary")
    if ! grep -Fq '/usr/lib/liblzma.5.dylib ' <<< "$libraries"; then
        echo "Expected the system liblzma in $binary" >&2
        exit 1
    fi
done
python3 tests/test_cli.py "$products/Release/cmdMultiPatch"
bash tests/test_app.sh "$derived_data"
bash tests/test_install.sh
