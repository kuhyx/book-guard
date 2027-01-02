#!/bin/bash
# ============================================================================
# install.sh -- install book-guard for real use.
#
# Builds the Dart program into ~/.local/lib/book_guard, where the systemd units
# start it. The Python one goes into the SYSTEM python's user site-packages, as
# the way back (scripts/pc_side.sh); its imports are verified with that exact
# interpreter. Idempotent. Safe to re-run after any change.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_DIR
readonly SYSTEM_PYTHON="${BOOK_GUARD_PYTHON:-/usr/bin/python3}"
readonly UNIT_DIR="${HOME}/.config/systemd/user"
readonly HMAC_KEY="/etc/workout-locker/hmac.key"
readonly READING="${HOME}/data/cloud/Reading"
readonly CLAUDE_BIN="${HOME}/.local/bin/claude"
readonly UNITS=(
    book-guard.service
    book-guard.timer
    book-guard-inbox.service
    book-guard-inbox.path
    book-guard-inbox.timer
    book-guard-index.service
    book-guard-index.path
    book-guard-index.timer
    book-guard-grade.service
    book-guard-sync.service
    book-guard-wheel-todo.service
    book-guard-wheel-todo.timer
)
# A copy, not the checkout: the wheel-todo unit must not run a branch.
readonly LIB_DIR="${HOME}/.local/lib/book-guard"
readonly RESUME_HOOK_DIR="/usr/lib/systemd/system-sleep"
# The local models take ~20 GB each to load, plus the prompt's window.
readonly MODEL_NEEDS_MB=24000

log() { printf 'install: %s\n' "$1" >&2; }
fail() { printf 'install: FAILED -- %s\n' "$1" >&2; exit 1; }

install_package() {
    log "installing into the system python's user site-packages"
    "$SYSTEM_PYTHON" -m pip install --user --break-system-packages -q -e "$REPO_DIR" \
        || fail "pip install"
}

install_converters() {
    # Book-file text extraction: pandoc (epub, fb2, docx, odt, rtf; the mobi
    # Python package, a pyproject dependency, covers mobi/azw3), poppler
    # (pdftotext) and djvulibre (djvutxt).
    # Photo reading without a model: tesseract + its Polish model (page
    # text) and zbar (ISBN barcodes).
    local missing=()
    command -v pandoc >/dev/null || missing+=(pandoc-cli)
    command -v pdftotext >/dev/null || missing+=(poppler)
    command -v djvutxt >/dev/null || missing+=(djvulibre)
    command -v tesseract >/dev/null || missing+=(tesseract)
    [[ -f /usr/share/tessdata/pol.traineddata ]] || missing+=(tesseract-data-pol)
    command -v zbarimg >/dev/null || missing+=(zbar)
    # The embedding model of the page search runs on it.
    grep -q 'libonnxruntime\.so\.1 ' <<<"$(ldconfig -p)" || missing+=(onnxruntime-cpu)
    if (( ${#missing[@]} )); then
        log "installing ${missing[*]}"
        sudo pacman -S --needed --noconfirm "${missing[@]}" || fail "pacman ${missing[*]}"
    fi
}

model_memory_mb() {
    # RAM plus graphics memory: ollama spills from the card into RAM.
    local ram card=0
    ram=$(awk '/^MemTotal:/ {print int($2 / 1024)}' "${BOOK_GUARD_MEMINFO:-/proc/meminfo}") || return 1
    if command -v nvidia-smi >/dev/null; then
        card=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null \
            | awk '/^[0-9]+/ {sum += $1} END {print sum + 0}') || card=0
    fi
    echo $(( ram + card ))
}

install_local_models() {
    # The fallback grader and contents reader for when Claude is down or out
    # of usage (book_guard/_local.py). The names come from the code, so the
    # two cannot drift; `ollama pull` is a no-op for a model already there.
    # A PC too small to load them gets none (39 GB of download for nothing on
    # an 8 GB laptop): there a call says "local model unavailable" and the
    # grader goes on as it does when ollama is down.
    local memory
    memory=$(model_memory_mb) || fail "cannot read the size of the memory"
    if (( memory < MODEL_NEEDS_MB )); then
        log "no local models: they need ${MODEL_NEEDS_MB} MB of RAM and graphics memory, this PC has ${memory}"
        return 0
    fi
    command -v ollama >/dev/null || sudo pacman -S --needed --noconfirm ollama \
        || fail "pacman ollama"
    systemctl is-active --quiet ollama || sudo systemctl enable --now ollama \
        || fail "ollama service"
    # Captured first: a failing $(...) in a `for` list is silently empty.
    local models model
    models=$("$SYSTEM_PYTHON" -c 'from book_guard import _local as m; print(m.LOCAL_MODEL, m.LOCAL_VISION_MODEL)') \
        || fail "cannot read the local model names from book_guard._local"
    for model in $models; do
        log "pulling local model $model"
        ollama pull "$model" >/dev/null || fail "ollama pull $model"
    done
}

verify_runtime() {
    log "verifying imports with $SYSTEM_PYTHON"
    # Xlib: gatelock's grab probe (python-xlib, the [randr] extra). Missing,
    # the lock freezes on every grab retry while another app holds the grab.
    "$SYSTEM_PYTHON" -c "import book_guard, gatelock, crdt_sync, freedays, sickdays, focus_project, PIL, fastembed, Xlib.display; print('imports OK')" \
        || fail "a runtime dependency is missing from the system python"
    [[ -x "$CLAUDE_BIN" ]] || fail "no claude CLI at $CLAUDE_BIN (vision + grading need it)"
    [[ -r "$HMAC_KEY" ]] || fail "$HMAC_KEY unreadable -- the ledger cannot be signed"
}

install_program() {
    # Before the units: they name it, and a unit without its program is a lock
    # that does not lock. A failed build leaves the old program.
    log "building the Dart program"
    "$REPO_DIR/scripts/install_pc.sh" || fail "build of the Dart program"
}

install_units() {
    log "installing systemd user units into $UNIT_DIR"
    mkdir -p "$UNIT_DIR" "$READING"/{inbox,requests,responses,books}
    local unit
    for unit in "${UNITS[@]}"; do
        install -m 644 "$REPO_DIR/$unit" "$UNIT_DIR/"
    done
    install -Dm 755 "$REPO_DIR/scripts/sync_wheel_issue_to_todo.sh" \
        "$LIB_DIR/sync_wheel_issue_to_todo.sh"
    systemctl --user daemon-reload
    systemctl --user enable --now book-guard-inbox.path book-guard-inbox.timer book-guard.timer \
        book-guard-index.path book-guard-index.timer book-guard-wheel-todo.timer
    # Enabled for login arming, not started: starting it now would run the
    # gate immediately, which is the timer's and the next login's job.
    systemctl --user enable book-guard.service
}

install_resume_hook() {
    # A root system-sleep hook (sudo, like pacman above): on resume past the
    # 11:00 slot it starts book-guard.service as each user who has the unit,
    # so a slot that a suspend crossed is still decided (book-guard-resume.sh).
    log "installing the resume hook into $RESUME_HOOK_DIR"
    sudo install -m 755 -o root -g root "$REPO_DIR/book-guard-resume.sh" \
        "$RESUME_HOOK_DIR/book-guard-resume" || fail "resume hook"
}

main() {
    install_converters
    install_package
    install_local_models
    verify_runtime
    install_program
    install_units
    install_resume_hook
    log "done -- uploads: $READING ; status: book-guard status"
}

# Sourced (by the tests), it only defines the functions.
[[ "${BASH_SOURCE[0]}" != "$0" ]] || main "$@"
