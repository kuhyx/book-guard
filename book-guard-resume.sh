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
#
# The user is each login user (uid 1000-59999) whose home holds the user unit
# that install.sh puts there; BOOK_GUARD_USER names one user in its place.
# Until 2026-12-23 the name was fixed as kuhy, so on a PC whose user has
# another name (the Yoga: kuchy) the hook started nothing. The file is the
# same on every PC: install.sh copies it as it is.
# ============================================================================

set -uo pipefail

readonly SLOT_HHMM=1100
readonly UNIT="book-guard.service"
readonly UNIT_IN_HOME=".config/systemd/user/$UNIT"

log() { printf 'book-guard-resume: %s\n' "$1"; }

# One name per line: the users whose book-guard.service is started.
users() {
    if [[ -n "${BOOK_GUARD_USER:-}" ]]; then
        printf '%s\n' "$BOOK_GUARD_USER"
        return 0
    fi
    local name uid home
    while IFS=: read -r name _ uid _ _ home _; do
        [[ "$uid" =~ ^[0-9]+$ ]] || continue
        (( 10#$uid >= 1000 && 10#$uid < 60000 )) || continue
        [[ -f "$home/$UNIT_IN_HOME" ]] && printf '%s\n' "$name"
    done < <(getent passwd)
    return 0
}

start_as() {
    local name="$1" clock="$2" uid
    if ! uid=$(id -u "$name"); then
        log "no user $name: $UNIT not started"
        return 0
    fi
    if runuser -u "$name" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
        systemctl --user start "$UNIT"; then
        log "resumed at $clock: started $UNIT as $name"
    else
        log "resumed at $clock: could not start $UNIT as $name"
    fi
}

main() {
    [[ "${1:-}" == post ]] || exit 0

    local clock hhmm name started=0
    clock=$(date +%H:%M)
    hhmm=${clock//:/}
    if (( 10#$hhmm < SLOT_HHMM )); then
        log "resumed at $clock, before the 11:00 slot: the slot decides"
        exit 0
    fi
    while IFS= read -r name; do
        start_as "$name" "$clock"
        started=1
    done < <(users)
    if (( ! started )); then
        log "resumed at $clock: no user has $UNIT_IN_HOME: nothing started"
    fi
    exit 0
}

main "$@"
