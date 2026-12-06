#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app_dir="${APP_INSTALL_DIR:-$HOME/Applications}"
cli_dir=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --with-cli)
            cli_dir="${CLI_INSTALL_DIR:-$HOME/.local/bin}"
            shift
            ;;
        --cli-dir)
            cli_dir="$2"
            shift 2
            ;;
        --app-dir)
            app_dir="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: scripts/install.sh [--app-dir DIR] [--with-cli | --cli-dir DIR]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

derived_data="${DERIVED_DATA_DIR:-$PWD/build}"
DERIVED_DATA_DIR="$derived_data" scripts/build-and-test.sh
products="$(cd "$derived_data" && pwd)/Build/Products/Release"

osascript -e 'tell application "MultiPatch" to quit' >/dev/null 2>&1 || true

mkdir -p "$app_dir"
target_app="$app_dir/MultiPatch.app"
if [[ -d "$target_app" ]]; then
    backup="/tmp/MultiPatch-backup-$(date +%Y%m%d-%H%M%S).app"
    mv "$target_app" "$backup"
    echo "Backed up previous app to $backup"
fi

ditto "$products/MultiPatch.app" "$target_app"
codesign --force --deep --sign - "$target_app"
echo "Installed $target_app"

if [[ -n "$cli_dir" ]]; then
    mkdir -p "$cli_dir"
    install -m 0755 "$products/cmdMultiPatch" "$cli_dir/cmdMultiPatch"
    codesign --force --sign - "$cli_dir/cmdMultiPatch"
    echo "Installed $cli_dir/cmdMultiPatch"
fi
