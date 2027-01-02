#!/bin/bash
# ============================================================================
# run.sh -- open the desktop app, and attach an ebook file when one is named.
#
# Usage: ./run.sh                  open the app
#        ./run.sh EBOOK            ... and attach EBOOK to the current book
#        ./run.sh EBOOK ISBN       ... register ISBN first: it becomes the
#                                  current book, and gets EBOOK
#
# In the app: the Book tab, then the paper clip.
#
# The app is (re)built by scripts/install_desktop.sh, only when app/ changed
# since the installed build; the stamp is the one scripts/deploy.sh keeps.
# The app runs on after this script ends; closing its window leaves its small
# local server up, as the menu entry does.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_DIR
readonly BUNDLE="${HOME}/.local/share/book-guard-desktop/bundle"
readonly APP="${BUNDLE}/bin/book_guard_desktop"
readonly GUARD="${HOME}/.local/bin/book-guard"
readonly STATE="${XDG_STATE_HOME:-${HOME}/.local/state}/book-guard"
readonly STAMP="${STATE}/deploy/desktop"
readonly LOG="${STATE}/desktop.log"
readonly URL="http://localhost:${BOOK_GUARD_WRAPPER_PORT:-8773}"
readonly INPUTS=(app scripts/install_desktop.sh)

log() { printf 'run: %s\n' "$1" >&2; }
fail() { printf 'run: FAILED -- %s\n' "$1" >&2; exit 1; }
usage() { sed -n '/^# Usage:/,/^#$/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; }

build_if_changed() {
    local key dirty
    # One line, as deploy.sh writes it.
    key="$(git -C "$REPO_DIR" rev-parse "${INPUTS[@]/#/HEAD:}" | paste -sd' ')"
    dirty="$(git -C "$REPO_DIR" status --porcelain -- "${INPUTS[@]}")"
    if [[ -z "$dirty" && -x "$APP" && -s "${BUNDLE}/web/index.html" &&
        "$(cat "$STAMP" 2>/dev/null || true)" == "$key" ]]; then
        return 0
    fi
    # Gone first: a build of uncommitted work must not pass for a deployed one.
    rm -f "$STAMP"
    "${REPO_DIR}/scripts/install_desktop.sh" || fail "the desktop app was not built"
    if [[ -z "$dirty" ]]; then
        mkdir -p "$(dirname "$STAMP")"
        echo "$key" >"$STAMP"
    fi
}

open_app() {
    mkdir -p "$STATE"
    setsid -f "$APP" >"$LOG" 2>&1 </dev/null
    local _
    for _ in {1..50}; do
        if curl -fs -o /dev/null "$URL"; then
            log "the app is open (log: ${LOG})"
            return 0
        fi
        sleep 0.2
    done
    cat "$LOG" >&2
    fail "the app does not answer on ${URL}"
}

attach() {
    local file="$1" isbn="${2:-}"
    log "attaching $(basename "$file"); a new file can take minutes, the Book tab shows how far it is"
    if [[ -n "$isbn" ]]; then
        "$GUARD" add "$isbn" --file "$file"
    else
        "$GUARD" attach "$file"
    fi
}

main() {
    case "${1:-}" in
    -h | --help) usage; return 0 ;;
    -*) usage >&2; fail "unknown option $1" ;;
    esac
    (($# <= 2)) || { usage >&2; fail "too many arguments (quote a name with spaces)"; }
    # Before the build: a typo should not cost a minute.
    if (($#)); then
        [[ -f "$1" && -r "$1" ]] || fail "no such ebook file: $1"
        [[ -x "$GUARD" ]] || fail "no book-guard program at ${GUARD}: run ./install.sh first"
    fi
    build_if_changed
    open_app
    if (($#)); then attach "$@"; fi
}

main "$@"
