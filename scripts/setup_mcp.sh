#!/bin/bash
# ============================================================================
# setup_mcp.sh -- registers book-guard's MCP server at user scope, so
# /book-check works from any directory. The server is a command of the program
# that install.sh builds. Idempotent.
# ============================================================================

set -euo pipefail

readonly PROGRAM="${HOME}/.local/lib/book_guard/book_guard"
readonly CLAUDE_BIN="${HOME}/.local/bin/claude"

log() { printf 'setup_mcp: %s\n' "$1" >&2; }

main() {
    [[ -x "$PROGRAM" ]] || {
        log "no $PROGRAM: run install.sh"
        exit 1
    }
    # One that still names the old Python venv is replaced.
    local now
    now="$("$CLAUDE_BIN" mcp get book-guard 2>/dev/null || true)"
    if [[ "$now" != *"$PROGRAM"* ]]; then
        [[ -z "$now" ]] || "$CLAUDE_BIN" mcp remove --scope user book-guard
        log "registering the book-guard MCP server at user scope"
        "$CLAUDE_BIN" mcp add --scope user book-guard -- "$PROGRAM" mcp
    fi
    log "done"
}

main "$@"
