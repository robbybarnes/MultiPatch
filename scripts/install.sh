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
            if [[ -z "${2:-}" ]]; then echo "--cli-dir requires a directory" >&2; exit 1; fi
            cli_dir="$2"
            shift 2
            ;;
        --app-dir)
            if [[ -z "${2:-}" ]]; then echo "--app-dir requires a directory" >&2; exit 1; fi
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
cli_stage=""
cleanup() {
    rm -rf "$stage"
    if [[ -n "$cli_stage" ]]; then rm -rf "$cli_stage"; fi
}
trap cleanup EXIT
ditto "$products/MultiPatch.app" "$stage/MultiPatch.app"
codesign --force --options runtime --sign - "$stage/MultiPatch.app"
codesign --verify --strict "$stage/MultiPatch.app"

cli_product=""
if [[ -n "$cli_dir" ]]; then
    mkdir -p "$cli_dir"
    cli_stage=$(mktemp -d "$cli_dir/.MultiPatch-install.XXXXXX")
    cli_product="$cli_stage/cmdMultiPatch"
    install -m 0755 "$products/cmdMultiPatch" "$cli_product"
    codesign --force --options runtime --sign - "$cli_product"
    codesign --verify --strict "$cli_product"
fi

target_app="$app_dir/MultiPatch.app"
if [[ -d "$target_app" ]]; then
    osascript -e 'if application id "com.robbybarnes.MultiPatch" is running then tell application id "com.robbybarnes.MultiPatch" to quit' >/dev/null 2>&1 || true
fi
scripts/replace-install.sh "$stage/MultiPatch.app" "$target_app" "$cli_product" "$cli_dir/cmdMultiPatch"
echo "Installed $target_app"
if [[ -n "$cli_dir" ]]; then echo "Installed $cli_dir/cmdMultiPatch"; fi
