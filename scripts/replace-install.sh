#!/bin/bash
# Move already signed products into place. Each staging folder is on the target volume.
set -euo pipefail
app_stage=$1
app_target=$2
cli_stage=${3:-}
cli_target=${4:-}
backup=
published=false

rollback() {
    if [[ $published == true ]]; then
        mv "$app_target" "$app_stage" || { echo "Cannot undo installation in $app_target" >&2; return 1; }
    fi
    if [[ -n "$backup" && ( -e "$backup/MultiPatch.app" || -L "$backup/MultiPatch.app" ) ]]; then
        mv "$backup/MultiPatch.app" "$app_target" || { echo "Restore the previous app from $backup" >&2; return 1; }
        rmdir "$backup"
    fi
}

trap rollback EXIT
if [[ -e "$app_target" || -L "$app_target" ]]; then
    backup=$(mktemp -d "$(dirname "$app_target")/.MultiPatch-backup.XXXXXXXX")
    mv "$app_target" "$backup/MultiPatch.app"
fi
mv "$app_stage" "$app_target"
published=true
if [[ -n "$cli_stage" ]]; then
    if [[ -d "$cli_target" ]]; then echo "CLI destination is a directory." >&2; exit 1; fi
    mv -f "$cli_stage" "$cli_target"
fi
trap - EXIT
if [[ -n "$backup" ]]; then echo "Backed up previous app to $backup/MultiPatch.app"; fi
