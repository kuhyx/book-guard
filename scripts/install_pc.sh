#!/bin/bash
# Puts the PC side in Dart where the units start it. Nothing is built when
# packages/ is the same as in the last build. On a PC that is on the Python
# side (scripts/pc_side.sh) the build waits beside it.
# Usage: scripts/install_pc.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
out="$HOME/.local/lib/book_guard"
if [[ -d "$out.dart" ]]; then out="$out.dart"; fi
if [[ "$(cat "$out/source_tree" 2>/dev/null || true)" == "$(git rev-parse HEAD:packages)" &&
    -z "$(git status --porcelain -- packages)" ]]; then
    echo "install_pc: packages/ unchanged, build skipped"
else
    scripts/build_pc.sh "$out"
fi
# pip puts the Python program here, so this comes after each pip.
mkdir -p "$HOME/.local/bin"
ln -sfn "$HOME/.local/lib/book_guard/book_guard" "$HOME/.local/bin/book-guard"
scripts/pc_side.sh status
