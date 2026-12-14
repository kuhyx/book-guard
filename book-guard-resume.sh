#!/bin/bash
# ============================================================================
# book-guard-resume -- systemd system-sleep hook. install.sh installs it, root
# owned, as /usr/lib/systemd/system-sleep/book-guard-resume.
#
# The 11:00 slot (book-guard.timer, LOCK_SLOT in book_guard/_constants.py)
# decides today's own count. A machine that was suspended through that slot
# can miss the timer, so on resume past 11:00 this starts book-guard.service
# as the user. Before 11:00 it does nothing: the slot itself decides. Only the
# "post" phase acts; systemd passes the phase as $1 and the sleep type as $2.
# Always exits 0: a failed resume must never be reported as a failed sleep.
# ============================================================================

set -uo pipefail

readonly SLOT_HHMM=1100
readonly UNIT="book-guard.service"
readonly USER_NAME="${BOOK_GUARD_USER:-kuhy}"

log() { printf 'book-guard-resume: %s\n' "$1"; }

main() {
    [[ "${1:-}" == post ]] || exit 0

    local clock hhmm uid
    clock=$(date +%H:%M)
    hhmm=${clock//:/}
    if (( 10#$hhmm < SLOT_HHMM )); then
        log "resumed at $clock, before the 11:00 slot: the slot decides"
        exit 0
    fi
    if ! uid=$(id -u "$USER_NAME"); then
        log "no user $USER_NAME: $UNIT not started"
        exit 0
    fi
    if runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
        systemctl --user start "$UNIT"; then
        log "resumed at $clock: started $UNIT as $USER_NAME"
    else
        log "resumed at $clock: could not start $UNIT as $USER_NAME"
    fi
    exit 0
}

main "$@"
