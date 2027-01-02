#!/bin/bash
# Which book_guard the units, the evening chain and Claude run on this PC: the
# Dart program, or the Python one, the way back. Both use the same files, and
# all of them start the one path PROGRAM, so they always change together.
# Usage: scripts/pc_side.sh dart|python|status
# A lock that is on the screen now stays; the next start takes the other one.
set -euo pipefail

readonly LIVE="$HOME/.local/lib/book_guard"
readonly PROGRAM="$LIVE/book_guard"
# Where the Dart program waits while Python is on; a build goes there too.
readonly ASIDE="$LIVE.dart"
readonly PY=/usr/bin/python3

side() {
    if [[ -d "$ASIDE" ]]; then echo python; else echo dart; fi
}

case "${1:-}" in
    python)
        if [[ "$(side)" == python && -x "$PROGRAM" ]]; then echo python; exit 0; fi
        (cd / && "$PY" -c 'import book_guard._cli, book_guard._lock') || {
            echo "pc_side: $PY has no book_guard: run install.sh" >&2
            exit 1
        }
        new="$(mktemp -d "$LIVE.XXXXXX")"
        cat > "$new/book_guard" <<'RUN'
#!/bin/bash
# scripts/pc_side.sh put this here: the way back to Python.
if [[ "${1:-}" == mcp ]]; then
    exec "$HOME/.venvs/book-guard-mcp/bin/python" -m book_guard._mcp
fi
exec /usr/bin/python3 -m book_guard "$@"
RUN
        chmod 755 "$new" "$new/book_guard"
        # Not there twice: a switch that was stopped half-way goes on.
        [[ -d "$ASIDE" ]] || mv "$LIVE" "$ASIDE"
        mv "$new" "$LIVE"
        ;;
    dart)
        if [[ "$(side)" == python ]]; then
            "$ASIDE/book_guard" --help > /dev/null
            rm -rf "$LIVE"
            mv "$ASIDE" "$LIVE"
        fi
        ;;
    status) ;;
    *)
        echo "usage: scripts/pc_side.sh dart|python|status" >&2
        exit 2
        ;;
esac
[[ -x "$PROGRAM" ]] || { echo "pc_side: no $PROGRAM: run install.sh" >&2; exit 1; }
side
