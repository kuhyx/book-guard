#!/bin/bash
# Builds the PC side in Dart into one folder:
#   FOLDER/book_guard             every command
#   FOLDER/gate/book_guard_gate   the lock window
# Usage: scripts/build_pc.sh FOLDER
set -euo pipefail
out="$(realpath -m "${1:?usage: scripts/build_pc.sh FOLDER}")"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

(cd packages/book_guard_pc && dart pub get --enforce-lockfile)
(cd packages/book_guard_gate && flutter pub get --enforce-lockfile &&
    flutter build linux --release)

# The new folder comes whole, by a rename: a timer may start the lock now.
mkdir -p "$(dirname "$out")"
new="$(mktemp -d "$(dirname "$out")/.book_guard.XXXXXX")"
trap 'rm -rf "$new"' EXIT
(cd packages/book_guard_pc &&
    dart compile exe bin/book_guard.dart -o "$new/book_guard")
cp -R packages/book_guard_gate/build/linux/x64/release/bundle "$new/gate"
"$new/book_guard" --help > /dev/null
[[ -x "$new/gate/book_guard_gate" ]] || {
    echo "build_pc: the build left no lock window" >&2
    exit 1
}
# install.sh skips the next build when this is the same.
if [[ -z "$(git status --porcelain -- packages)" ]]; then
    git rev-parse HEAD:packages > "$new/source_tree"
fi
chmod 755 "$new"
rm -rf "$out.old"
if [[ -e "$out" ]]; then mv "$out" "$out.old"; fi
mv "$new" "$out"
rm -rf "$out.old"
trap - EXIT
echo "build_pc: $out is the PC side of $(git rev-parse --short HEAD)"
