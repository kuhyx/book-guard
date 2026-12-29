# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One snapshot of everything: sessions with verdicts, pace, and the verdict.

Every surface -- the lock window, the CLI, NEXT.txt, the MCP server -- renders
this one object, so they can never disagree about what is owed.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import TYPE_CHECKING

import freedays

from book_guard import _ebook_sessions, _ledger, _manual_pages, _photos, _sick
from book_guard._books import Book, current
from book_guard._constants import (
    DAILY_PASS_PAGES,
    ESCAPES_PER_MONTH,
    GATE_START_DATE,
    LOCK_SLOT,
    RESPLIT_DATE,
)
from book_guard._daily_lock import kept, one_number
from book_guard._ebook_credit import joined
from book_guard._ebook_overlap import book_of, breaks, clashes
from book_guard._ledger import ESCAPE, ESCAPE_UNDONE
from book_guard._pace import Pace, compute_pace
from book_guard._quiz import READING, credited
from book_guard._session_times import (
    SessionTimes,
    apply_times,
    apply_widened,
    load_times,
    widened,
)
from book_guard._sessions import (
    NEEDS_QUIZ,
    Session,
    build_sessions,
    open_start,
)

if TYPE_CHECKING:
    from collections.abc import Callable

    from book_guard._ledger import Entry, Ledger
    from book_guard._paths import Paths
    from book_guard._photos import PhotoRecord

CREDITED = "credited"
OVERLAP = "overlaps-app-reading"
"""A paper session whose hours were already read in the app: not counted."""


@dataclass(frozen=True)
class SessionView:
    """A session and its status (a ledger credit wins over the protocol).

    A failed summary keeps the protocol's status (``needs-quiz``) until a
    rewrite passes: every surface that asks for a summary asks again, as
    many times as it takes.
    """

    session: Session
    book: Book | None
    status: str
    verdicts: tuple[Entry, ...] = ()

    @property
    def last_verdict(self) -> Entry | None:
        """The newest credit/reject row, if a summary was graded at all."""
        graded = [e for e in self.verdicts if e.detail.get("grader") != READING]
        return graded[-1] if graded else None


@dataclass(frozen=True)
class Snapshot:
    """Everything any surface needs, derived once."""

    today: date
    book: Book | None
    sessions: list[SessionView]
    open_start: PhotoRecord | None
    pace: Pace
    sick_days: frozenset[date]
    """The sick days book-guard stands down on (:func:`_sick.standing_down`:
    a sick day that keeps ``book`` is not one), as read for this snapshot."""
    escaped_today: bool
    escapes_left: int
    locked: bool
    reason: str

    @property
    def sick_today(self) -> bool:
        """Today is a sick day: the gate stands down and today asks nothing."""
        return self.today in self.sick_days

    def with_status(self, *statuses: str) -> list[SessionView]:
        """Sessions currently in any of ``statuses``."""
        return [s for s in self.sessions if s.status in statuses]


def _session_views(
    ledger: Ledger,
    records: dict[str, PhotoRecord],
    times: SessionTimes,
    app: list[Session],
) -> list[SessionView]:
    """Photo sessions and in-app sessions (joined), in the order they ended."""
    verdicts = ledger.verdicts()
    signed = widened(ledger)
    views = []
    paper = build_sessions(_manual_pages.pages(ledger, records), breaks(app, ledger))
    for session in sorted([*paper, *joined(app)], key=lambda s: s.end.taken):
        apply_times(session, times)
        apply_widened(session, signed)
        parts = [verdicts.get(i, []) for i in session.ledger_ids]
        found = [e for rows in parts for e in rows]
        status = OVERLAP if clashes(session, app) else session.state
        if all(credited(rows) for rows in parts):
            status = CREDITED
        book = book_of(ledger, session)
        views.append(SessionView(session, book, status, tuple(found)))
    return views


def _verdict(
    today: date, pace: Pace, *, sick: bool, free: bool, escaped: bool
) -> tuple[bool, str]:
    if today < GATE_START_DATE:
        return False, f"book-guard starts on {GATE_START_DATE}"
    if sick:
        # First, so the reason names it even when on pace: the gate stands
        # down for the whole day; its share moves to the days left (_resplit).
        return False, "today is a sick day"
    if not pace.behind:
        # Reading caught up: that is the reason it is open, whatever else
        # happened today (an escape used this morning no longer matters).
        return False, "on pace"
    if pace.passed_today:
        # Reading anything beats reading nothing: a 20-page day opens the
        # lock while the debt stays, spread over the days left.
        return False, (
            f"{pace.pages_today} pages read today "
            f"(still {pace.behind} behind the pace line)"
        )
    excuse = (
        "today is a free day"
        if free
        else "today's lock was skipped with the escape hatch"
        if escaped
        else None
    )
    if excuse is not None:
        return False, excuse
    short = DAILY_PASS_PAGES - pace.pages_today
    return True, (
        f"{pace.behind} pages behind the pace line; {short} more "
        f"{'page' if short == 1 else 'pages'} read today open it"
    )


@dataclass(frozen=True)
class _Calendar:
    """Which days are free and which stand down sick."""

    is_free: Callable[[date], bool]
    sick: frozenset[date]


def _decide(
    ledger: _ledger.Ledger,
    day: date,
    pace: Pace,
    cal: _Calendar,
    *,
    escaped: bool,
    after_slot: bool = False,
) -> tuple[bool, str]:
    """Locked or not, and why: the one-number rule from the resplit."""
    flags = {"sick": day in cal.sick, "free": cal.is_free(day), "escaped": escaped}
    if day < RESPLIT_DATE:
        locked, reason = _verdict(day, pace, **flags)
    else:
        yesterday = day - timedelta(days=1)
        kept_yesterday = kept(ledger, yesterday, cal.is_free, sick=cal.sick)
        locked, reason = one_number(
            pace, kept_yesterday=kept_yesterday, after_slot=after_slot, **flags
        )
    return locked, _sick.focus_reason(day, reason) if flags["sick"] else reason


def _escapes_of_month(ledger: Ledger, day: date) -> list[Entry]:
    """The escapes spent in ``day``'s month and not cancelled by an unescape."""
    month = day.isoformat()[:7]
    undone = {e.day for e in ledger.of_kind(ESCAPE_UNDONE)}
    spent = (e for e in ledger.of_kind(ESCAPE) if e.day not in undone)
    return [e for e in spent if e.day.startswith(month)]


def _reading(
    paths: Paths, ledger: Ledger
) -> tuple[list[SessionView], PhotoRecord | None]:
    """Every session (paper and in-app) and the open paper start photo."""
    records = _photos.load(paths.photos)
    app = _ebook_sessions.sessions(paths)
    views = _session_views(ledger, records, load_times(paths.session_times), app)
    return views, open_start(_manual_pages.pages(ledger, records), breaks(app, ledger))


def _slot_passed(day: date, clock: datetime) -> bool:
    """Whether ``clock`` is at or past :data:`LOCK_SLOT` on ``day`` (or after it)."""
    return clock.date() > day or (clock.date() == day and clock.time() >= LOCK_SLOT)


def snapshot(
    paths: Paths,
    *,
    today: date | None = None,
    is_free: Callable[[date], bool] | None = None,
    sick: frozenset[date] | None = None,
    now: datetime | None = None,
) -> Snapshot:
    """Read the ledger and photo cache and derive the full state.

    ``now`` is the clock the decision is made at (default: the real clock,
    read once). ``today`` defaults to ``now``'s day. With ``today`` alone and
    no ``now`` there is no clock, so the 11:00 slot does not apply and the
    verdict is the one it always was (demos, tests). ``sick`` defaults to the
    shared pool's days that do not keep ``book``
    (:func:`_sick.standing_down`), which reads as no sick day at all when it
    is unreadable: the gate fails closed.

    Raises:
        ValueError: The ledger or photo cache is corrupt.
    """
    if today is None:
        now = now or datetime.now().astimezone()
        today = now.date()
    day = today
    after_slot = now is not None and _slot_passed(day, now)
    free_check = is_free or freedays.is_free_day
    sick_days = _sick.standing_down(day) if sick is None else sick
    ledger = _ledger.load(paths.ledger, paths.key_file)
    if now is not None:
        ledger = _ledger.as_of(ledger, now)
    sessions, started = _reading(paths, ledger)
    pace = compute_pace(ledger, day, free_check, sick=sick_days)
    escapes = _escapes_of_month(ledger, day)
    escaped = any(e.day == day.isoformat() for e in escapes)
    locked, reason = _decide(
        ledger,
        day,
        pace,
        _Calendar(free_check, sick_days),
        escaped=escaped,
        after_slot=after_slot,
    )
    return Snapshot(
        today=day,
        book=current(ledger),
        sessions=sessions,
        open_start=started,
        pace=pace,
        sick_days=sick_days,
        escaped_today=escaped,
        escapes_left=max(0, ESCAPES_PER_MONTH - len(escapes)),
        locked=locked,
        reason=reason,
    )


def awaiting_quiz(snap: Snapshot) -> list[SessionView]:
    """Sessions whose summary is the only thing missing."""
    return snap.with_status(NEEDS_QUIZ)
