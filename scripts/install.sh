#!/bin/bash
set -euo pipefail
start_dir=$PWD
cd "$(dirname "$0")/.."

# Relative install paths are relative to where the script was invoked, not to the repository.
absolute() {
    if [[ -z "$1" ]]; then echo "An install directory cannot be empty." >&2; exit 1; fi
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$start_dir/$1" ;;
    esac
}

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

app_dir=$(absolute "$app_dir")
if [[ -n "$cli_dir" ]]; then cli_dir=$(absolute "$cli_dir"); fi

derived_data="${DERIVED_DATA_DIR:-$PWD/build}"
DERIVED_DATA_DIR="$derived_data" scripts/build-and-test.sh
products="$(cd "$derived_data" && pwd)/Build/Products/Release"

# Copy and sign beside the destination, then swap. A failure leaves the current install untouched.
mkdir -p "$app_dir"
stage=$(mktemp -d "$app_dir/.MultiPatch-install.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "$products/MultiPatch.app" "$stage/MultiPatch.app"
codesign --force --options runtime --sign - "$stage/MultiPatch.app"
codesign --verify --strict "$stage/MultiPatch.app"

osascript -e 'tell application id "com.robbybarnes.MultiPatch" to quit' >/dev/null 2>&1 || true

target_app="$app_dir/MultiPatch.app"
if [[ -e "$target_app" || -L "$target_app" ]]; then
    backup="/tmp/MultiPatch-backup-$(date +%Y%m%d-%H%M%S).app"
    mv "$target_app" "$backup"
    echo "Backed up previous app to $backup"
fi
mv "$stage/MultiPatch.app" "$target_app"
echo "Installed $target_app"

if [[ -n "$cli_dir" ]]; then
    mkdir -p "$cli_dir"
    install -m 0755 "$products/cmdMultiPatch" "$stage/cmdMultiPatch"
    codesign --force --options runtime --sign - "$stage/cmdMultiPatch"
    mv -f "$stage/cmdMultiPatch" "$cli_dir/cmdMultiPatch"
    echo "Installed $cli_dir/cmdMultiPatch"
fi
