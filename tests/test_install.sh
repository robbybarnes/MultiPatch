#!/bin/bash
set -euo pipefail
replace="$(cd "$(dirname "$0")/.." && pwd)/scripts/replace-install.sh"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
cd "$sandbox"
mkdir 'New App' MultiPatch.app
touch 'New App/new' MultiPatch.app/old
echo old > cli
if "$replace" missing MultiPatch.app 2>/dev/null; then exit 1; fi
test -e MultiPatch.app/old
if "$replace" 'New App' MultiPatch.app missing cli 2>/dev/null; then exit 1; fi
test -e MultiPatch.app/old
test -e 'New App/new'
grep -qx old cli
echo new > 'New CLI'
"$replace" 'New App' MultiPatch.app 'New CLI' cli
test -e MultiPatch.app/new
test -e .MultiPatch-backup.*/MultiPatch.app/old
grep -qx new cli
