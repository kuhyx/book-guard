# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Reading in the app is its own proof: joined and credited without a summary.

The summary exists to check that paper pages were read. In the app the
reading itself is recorded -- which text was on screen, from when to when --
so a session that kept :data:`~book_guard._constants.MIN_SECONDS_PER_PAGE`
is credited as it arrives (kuhy, 2026-12-29), marked
``detail.grader == "reading"``.

Closing the book and opening it again soon after is one session, not two
(:func:`joined`). Only the views are joined: every stored read keeps its own
ledger row, so nothing is credited twice and no row is ever rewritten.
"""

from __future__ import annotations

from dataclasses import replace
from datetime import timedelta
from typing import TYPE_CHECKING, Final

from book_guard import _ebook_sessions, _ledger
from book_guard._ebook_overlap import book_of
from book_guard._flock import exclusive
from book_guard._quiz import READING, Verdict, credited, record_verdict
from book_guard._sessions import TOO_FAST, Session

if TYPE_CHECKING:
    from book_guard._ledger import Entry
    from book_guard._paths import Paths

JOIN_GAP: Final = timedelta(minutes=10)
"""Longest break between two reads of one session (the app's ``joinGap``)."""


def _join(first: Session, then: Session) -> Session | None:
    """Both as one session, or None when they are two."""
    a, b = first.ebook, then.ebook
    gap = then.start.taken - first.end.taken
    if (
        a is None
        or b is None
        or a.isbn != b.isbn
        or first.end.page != then.start.page
        or gap > JOIN_GAP
    ):
        return None
    span = replace(
        a,
        end_offset=b.end_offset,
        later=(*a.later, b.key),
        pauses=a.pauses + gap.total_seconds(),
        last_page=b.last_page,
    )
    whole = Session(first.start, then.end, check_page=None, ebook=span)
    # Joined only while the whole keeps the pace: pages flipped through stay
    # on their own, uncredited, and never sink the reading before them.
    return None if whole.state == TOO_FAST else whole


def joined(app: list[Session]) -> list[Session]:
    """The in-app sessions, each run of reads with short breaks as one."""
    found: list[Session] = []
    for read in sorted(app, key=lambda s: s.start.taken):
        whole = _join(found[-1], read) if found else None
        if whole is None:
            found.append(read)
        else:
            found[-1] = whole
    return found


def credit_reads(paths: Paths) -> list[Entry]:
    """Credit every in-app read not credited yet; returns the new rows.

    Idempotent: a read's row is written once. One flipped through (too
    fast, alone and with the reads around it) stays uncredited.
    """
    with exclusive(paths):
        reads = {s.session_id: s for s in _ebook_sessions.sessions(paths)}
        ledger = _ledger.load(paths.ledger, paths.key_file)
        rows = [
            record_verdict(
                paths,
                book_of(ledger, reads[sid]),
                reads[sid],
                Verdict(passed=True, feedback="", ungraded=True, grader=READING),
                "",
            )
            for session in joined(list(reads.values()))
            if session.state != TOO_FAST
            for sid in session.ledger_ids
            if not credited(ledger.verdicts().get(sid, []))
        ]
    return [row for row in rows if row is not None]
