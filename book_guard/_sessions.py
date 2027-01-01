# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Pair page photos into reading sessions. Pure: records in, sessions out.

The protocol the phone side follows:

1. Photograph the open page when you start reading.
2. Photograph the open page when you stop (the last page you read).
3. Write the summary.

Until ``CHECK_DROP_DATE`` a third photo came between them: the *check
page*, a page from the start page to the stop page, both included, picked
from the photos' hashes. It is no longer asked for; the pairing below still
claims the old check photos, so every session id stays what it was.

Both ends count: a session is ``stop page - start page + 1`` pages, and a
stop on the start page is one page.

Walking the photos in capture order:

* a photo showing a pending session's check page, taken after that session
  ended, is that session's check photo -- from ``CHECK_DROP_DATE`` only
  when the phone labelled it ``check<N>`` (an old app;
  :mod:`book_guard._check_photos`);
* otherwise it closes the open session if it shows the start page (at least
  :data:`RETAKE_SECONDS` later -- sooner is a retaken start) or a later
  page, within :data:`MAX_SESSION` of the start;
* otherwise it opens a new session (a stale or backwards start is replaced).

Everything is re-derived from the photo cache on every run, so there is no
session state to go stale -- only the ledger's credit/reject verdicts.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

from book_guard._check_photos import check_page_for, claims_check
from book_guard._constants import MAX_SESSION, MIN_SECONDS_PER_PAGE, RETAKE_SECONDS
from book_guard._photos import MANUAL_START_NAME

if TYPE_CHECKING:
    from collections.abc import Sequence
    from datetime import datetime

    from book_guard._photos import PhotoRecord

TOO_FAST: Final = "too-fast"
NEEDS_CHECK: Final = "needs-check-photo"
"""No longer produced (``CHECK_DROP_DATE``); old app builds still read it."""
NEEDS_QUIZ: Final = "needs-quiz"


@dataclass(frozen=True)
class EbookSpan:
    """What was read in the app: the ebook text from one offset to another.

    An in-app session (``_ebook_sessions``) is a :class:`Session` whose
    start and end records are not photos: their ``page`` is the page map's
    estimate and their ``taken`` the Start/Stop taps.
    """

    key: str
    """The app's id for the session (its ledger id is ``session:ebook-<key>``)."""
    isbn: str
    start_offset: int
    end_offset: int
    later: tuple[str, ...] = ()
    """The ids of the reads joined to this one (``_ebook_credit.joined``)."""
    pauses: float = 0.0
    """Seconds the book was closed between them: not reading time."""
    last_page: int | None = None
    """The copy's last page, if known: read to its end, the span stops one past."""


@dataclass
class Session:
    """A start/end photo pair and, once taken, its check photo.

    Or a stretch read in the app (``ebook``): no photos, no check page.
    """

    start: PhotoRecord
    end: PhotoRecord
    check_page: int | None
    check: PhotoRecord | None = None
    started: datetime | None = None
    """A later start the reader set (``_session_times``); never earlier."""
    ended: datetime | None = None
    """An earlier end the reader set; never later."""
    ebook: EbookSpan | None = None
    """Read in the app, not on paper: its pages are estimates."""

    @property
    def started_at(self) -> datetime:
        """When reading began: the start photo, or the reader's later time."""
        return self.started or self.start.taken

    @property
    def ended_at(self) -> datetime:
        """When reading ended: the end photo, or the reader's earlier time."""
        return self.ended or self.end.taken

    @property
    def session_id(self) -> str:
        """Stable ledger id: the two photos' hashes, or the app's id."""
        if self.ebook is not None:
            return f"session:ebook-{self.ebook.key}"
        return f"session:{self.start.sha[:16]}-{self.end.sha[:16]}"

    @property
    def ledger_ids(self) -> tuple[str, ...]:
        """The ids its credit is under: one, or one per joined in-app read."""
        later = self.ebook.later if self.ebook is not None else ()
        return (self.session_id, *(f"session:ebook-{key}" for key in later))

    @property
    def pages(self) -> int:
        """Pages read: both the start and the stop page count.

        Read in the app, the end is the first page *not* read (an estimate).
        """
        span = int(self.end.page or 0) - int(self.start.page or 0)
        return span if self.ebook is not None else span + 1

    @property
    def shown_end(self) -> int | None:
        """The end page to show and to record: never past the book's last.

        Only a read in the app that reached the book's end differs: its end
        is the first page *not* read, and there is none.
        """
        last = self.ebook.last_page if self.ebook is not None else None
        end = self.end.page
        return min(end, last) if end is not None and last else end

    @property
    def seconds(self) -> float:
        """Time read: the photos' span, narrowed by any time the reader set."""
        pauses = self.ebook.pauses if self.ebook is not None else 0.0
        return (self.ended_at - self.started_at).total_seconds() - pauses

    @property
    def minutes(self) -> int:
        """Whole minutes read."""
        return int(self.seconds // 60)

    @property
    def state(self) -> str:
        """Where the session is in the protocol, before any ledger verdict."""
        if self.seconds < self.pages * MIN_SECONDS_PER_PAGE:
            return TOO_FAST
        return NEEDS_QUIZ

    @property
    def estimated(self) -> bool:
        """Its pages are the page map's estimate (read in the app)."""
        return self.ebook is not None

    @property
    def evidence(self) -> list[PhotoRecord]:
        """The photos whose transcribed text the grader sees (none in-app)."""
        if self.ebook is not None:
            return []
        # A manual start (``book-guard start``) shows no page.
        photos = (self.start, self.check, self.end)
        return [p for p in photos if p is not None and p.name != MANUAL_START_NAME]


def _closes(start: PhotoRecord, photo: PhotoRecord, after: PhotoRecord | None) -> bool:
    """Whether ``photo`` can be the stop of ``start``'s session.

    A later page always can. The same page only after a real minute of
    reading (a quicker one is the start photo retaken), and not when a later
    page follows within :data:`MAX_SESSION`: then ``photo`` is the start
    taken again and ``after`` its stop -- how photos of one page were always
    paired, so a session credited that way keeps its photos.
    """
    low, high = int(start.page or 0), int(photo.page or 0)
    if high != low:
        return high > low
    if (photo.taken - start.taken).total_seconds() < RETAKE_SECONDS:
        return False
    return not (
        after is not None
        and int(after.page or 0) > high
        and after.taken - photo.taken <= MAX_SESSION
    )


def _broken(start: PhotoRecord, photo: PhotoRecord, breaks: Sequence[datetime]) -> bool:
    """Reading moved to the app between ``start`` and ``photo``."""
    return any(start.taken < moment < photo.taken for moment in breaks)


def build_sessions(
    pages: list[PhotoRecord], breaks: Sequence[datetime] = ()
) -> list[Session]:
    """Every session the page photos form, oldest first.

    Args:
        pages: Accepted page photos in capture order
            (:func:`book_guard._photos.usable_pages`).
        breaks: When in-app sessions started: a start photo taken before
            one is closed by it, so the next photo is a new start (the
            reader went back to paper), never its stop.
    """
    sessions: list[Session] = []
    pending: list[Session] = []
    start: PhotoRecord | None = None
    for index, photo in enumerate(pages):
        if claims_check(pending, photo):
            continue
        following = pages[index + 1] if index + 1 < len(pages) else None
        if (
            start is None
            or not _closes(start, photo, following)
            or photo.taken - start.taken > MAX_SESSION
            or _broken(start, photo, breaks)
        ):
            start = photo
            continue
        session = Session(start, photo, check_page_for(start, photo))
        sessions.append(session)
        pending.append(session)
        start = None
    return sessions


def open_start(
    pages: list[PhotoRecord], breaks: Sequence[datetime] = ()
) -> PhotoRecord | None:
    """The start photo still waiting for its end photo, if any.

    None once an in-app session started after it (``breaks``).
    """
    consumed = {
        p.sha
        for s in build_sessions(pages, breaks)
        for p in (s.start, s.end, s.check)
        if p
    }
    rest = [p for p in pages if p.sha not in consumed]
    if not rest or not pages or rest[-1].sha != pages[-1].sha:
        return None
    if any(rest[-1].taken < moment for moment in breaks):
        return None
    return rest[-1]
