# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The operations the CLI, the timer and the lock window share."""

from __future__ import annotations

import logging
import shutil
import subprocess
import time
from typing import TYPE_CHECKING, Final

from book_guard import _ebook, _ebook_pictures, _ledger
from book_guard._app_handlers import HANDLERS
from book_guard._autogrant import auto_grant
from book_guard._books import current, normalise_chapters, register
from book_guard._constants import ESCAPE_PHRASE, UPLOAD_SETTLE_SECONDS
from book_guard._ebook_credit import credit_reads
from book_guard._flock import exclusive
from book_guard._grade_pass import GRADE_UNIT, waiting
from book_guard._grading import register_isbn
from book_guard._inbox import InboxResult, process_inbox, unsettled
from book_guard._indexer import INDEX_UNIT, kick, mark_queued
from book_guard._ledger import EASE, ESCAPE, ESCAPE_UNDONE, Entry
from book_guard._openlibrary import BookInfo
from book_guard._phone_logs import merge_phone, merge_reports
from book_guard._pictos import BOOK, GLYPH, toast_body, toast_icon
from book_guard._publish import write_next_file
from book_guard._requests import GRADED, handle_requests
from book_guard._state import Snapshot, awaiting_quiz, snapshot
from book_guard._sync import SYNC_UNIT

if TYPE_CHECKING:
    from datetime import date

    from book_guard._books import Chapter
    from book_guard._paths import Paths
    from book_guard._state import SessionView

_logger: Final = logging.getLogger(__name__)

ESCAPE_NO_ROOM: Final = "no_escapes_left"
ESCAPE_WRONG: Final = "wrong_phrase"
"""Why :func:`escape_today` refused (codes: the surfaces draw them, not say them)."""

_SETTLE_WAIT_MAX: Final = 120.0
"""Longest a run waits for in-flight uploads before leaving them to the timer."""


NOTIFY_TIMEOUT_S: Final = 0.9
"""Longest a pass waits on ``notify-send``: a dead daemon blocks it for good.

A short leash, not fire-and-forget ``Popen``: the oneshot unit's cgroup dies
at exit and would drop a slow toast, and the long-running lock window would
leak unreaped children.
"""


def notify(body: str, *, icon: str = "dialog-information") -> None:
    """A glyph-only desktop notification; silently skipped headless or empty.

    A hung or missing notification daemon only logs: the toast is a courtesy,
    never a reason to delay or fail the pass that sent it.
    """
    notifier = shutil.which("notify-send")
    if notifier and body:
        try:
            subprocess.run(
                [notifier, "-i", icon, GLYPH[BOOK], body],
                check=False,
                timeout=NOTIFY_TIMEOUT_S,
                # Detached stdio: a helper the notifier forks cannot hold the
                # caller's pipes (the journal, a lock window's log) open.
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except (subprocess.TimeoutExpired, OSError) as exc:
            _logger.warning("desktop toast skipped: %s", exc)


def process(
    paths: Paths, *, now: float | None = None, settle_wait: bool = True
) -> tuple[InboxResult, Snapshot]:
    """Read the inbox, register scanned barcodes, refresh NEXT.txt.

    Notifies only when this pass read something, so the 15-minute fallback
    timer stays quiet on an empty inbox.
    """
    merge_phone(paths)
    merge_reports(paths)
    with exclusive(paths):
        result = process_inbox(paths, now=now)
    # The .path unit fires as an upload *starts*, and events that land while
    # this run is active are not queued -- so a file still being written is
    # waited for here rather than left for the 15-minute fallback timer.
    waited = 0.0
    while (
        settle_wait
        and now is None
        and unsettled(paths.inbox)
        and waited < _SETTLE_WAIT_MAX
    ):
        time.sleep(UPLOAD_SETTLE_SECONDS)
        waited += UPLOAD_SETTLE_SECONDS
        with exclusive(paths):
            more = process_inbox(paths)
        result.read += more.read
        result.duplicates += more.duplicates
        result.new_isbns += more.new_isbns
        result.deferred = more.deferred
    for isbn in result.new_isbns:
        _logger.info("%s", register_isbn(paths, isbn)[1])
    for chapters in result.contents:
        _logger.info("%s", add_chapters(paths, chapters))
    # Requests after the photos, and outside the write lock: their handlers
    # take it themselves around each write, and a grading call must not
    # hold up the next photo pass. Book files are never indexed here --
    # photos come first; the index unit does it in the background.
    handle_requests(paths, HANDLERS, skip=GRADED)
    for row in credit_reads(paths):
        _logger.info("%s: read in the app, %s pages credited", row.day, row.amount)
    if mark_queued(paths):
        kick(INDEX_UNIT)
    if grant := auto_grant(paths):
        _logger.info("%s: today asks no pages, bonus granted", grant.day)
    snap = snapshot(paths)
    write_next_file(paths, snap)
    # After the photo pass is published: a new page photo moves the
    # in-app reader's page map (~0.1 s; nothing when no input changed). A
    # file in another language needs the model: the index unit's work.
    if _ebook.refresh(paths, later=lambda: kick(INDEX_UNIT)):
        write_next_file(paths, snap)
    # A book that just became the current one, or got its map just now.
    if _ebook_pictures.pending(paths):
        kick(INDEX_UNIT)
    if result.read:
        notify(toast_body(snap), icon=toast_icon(snap))
    # Last: the photos are out before a summary is even looked at.
    if waiting(paths):
        kick(GRADE_UNIT)
    # The other PCs' rows come in off this pass too: never a wait on the network.
    kick(SYNC_UNIT)
    return result, snap


def add_chapters(paths: Paths, chapters: tuple[Chapter, ...]) -> str:
    """Merge a contents photo's chapters into the current book's list."""
    with exclusive(paths):
        book = current(_ledger.load(paths.ledger, paths.key_file))
        if book is None:
            return "contents photo read, but no book is registered to attach it to"
        merged = normalise_chapters([*book.chapters, *chapters])
        info = BookInfo(book.title, book.author, book.pages, book.isbn)
        register(paths, info, chapters=merged)
    return f"{book.label}: {len(merged)} chapters"


def next_quiz(paths: Paths, *, session_id: str | None = None) -> SessionView | None:
    """The session to grade: ``session_id`` if given, else the oldest waiting."""
    pending = awaiting_quiz(snapshot(paths))
    if session_id is not None:
        pending = [v for v in pending if v.session.session_id == session_id]
    return pending[0] if pending else None


def escape_today(paths: Paths, typed: str) -> str | None:
    """Spend one escape on today; returns an error code, or ``None``.

    The escape forgives today's lock only. It credits no pages, so the
    deficit is still there tomorrow -- it buys a day, not a month.
    """
    snap = snapshot(paths)
    if snap.escapes_left <= 0:
        return ESCAPE_NO_ROOM
    if " ".join(typed.split()) != ESCAPE_PHRASE:
        return ESCAPE_WRONG
    day = snap.today.isoformat()
    with exclusive(paths):
        _ledger.append(
            paths.ledger, paths.key_file, Entry(f"escape:{day}", ESCAPE, day)
        )
    return None


def undo_escape(paths: Paths, day: date, reason: str) -> bool:
    """Cancel ``day``'s spent escape with an append-only ``unescape`` row.

    The escape row stays in the ledger; the day then counts as not escaped
    and the escape is not spent. Returns ``False`` (nothing written) when
    ``day`` has no escape or it is already undone.
    """
    key = day.isoformat()
    with exclusive(paths):
        ledger = _ledger.load(paths.ledger, paths.key_file)
        if not any(e.day == key for e in ledger.of_kind(ESCAPE)):
            return False
        return _ledger.append(
            paths.ledger,
            paths.key_file,
            Entry(f"unescape:{key}", ESCAPE_UNDONE, key, detail={"reason": reason}),
        )


def ease_day(paths: Paths, day: date, pages: int, reason: str) -> bool:
    """Take ``pages`` off ``day``'s number with an append-only ``ease`` row.

    The pages are not forgiven: from the resplit the next morning's split owes
    them to the days left (:mod:`book_guard._ease`). A day not yet reached
    takes effect on its morning. Returns ``False`` (nothing written) when
    ``pages`` is not positive or ``day`` already has an ease.
    """
    if pages <= 0:
        return False
    key = day.isoformat()
    with exclusive(paths):
        return _ledger.append(
            paths.ledger,
            paths.key_file,
            Entry(f"ease:{key}", EASE, key, pages, {"reason": reason}),
        )
