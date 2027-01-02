"""Drives the Python sessions and pace for `reading_twin_test.dart`."""

from datetime import date, datetime
import json
from pathlib import Path
import sys

from book_guard import _daily_lock, _manual_pages, _photos, _session_times
from book_guard._ledger import Entry, Ledger
from book_guard._pace import compute_pace
from book_guard._sessions import build_sessions, open_start

job = json.load(sys.stdin)
ledger = Ledger([Entry(**row) for row in job["rows"]])


def sessions() -> object:
    """Every session of the photo cache, and the cache written anew."""
    path = Path(job["photos"])
    photos = _photos.load(path)
    _photos.save(path, photos)
    pages = _manual_pages.pages(ledger, photos)
    breaks = [datetime.fromisoformat(at) for at in job["breaks"]]
    times = _session_times.load_times(Path(job["times"]))
    found = []
    for one in build_sessions(pages, breaks):
        _session_times.apply_times(one, times)
        _session_times.apply_widened(one, _session_times.widened(ledger))
        found.append(
            [
                one.session_id,
                one.pages,
                one.check_page,
                one.check and one.check.sha,
                one.started_at.isoformat(),
                one.ended_at.isoformat(),
                one.minutes,
                one.state,
                [photo.sha for photo in one.evidence],
            ]
        )
    last = open_start(pages, breaks)
    return [found, last and last.sha]


def pace() -> object:
    """The position and the lock of each asked day."""
    free = set(map(date.fromisoformat, job["free"]))
    sick = frozenset(map(date.fromisoformat, job["sick"]))
    out = []
    for name in job["days"]:
        day = date.fromisoformat(name)
        now = compute_pace(ledger, day, free.__contains__, sick=sick)
        locks = [
            _daily_lock.one_number(
                now,
                kept_yesterday=kept,
                sick=day in sick,
                free=day in free,
                escaped=escaped,
                after_slot=late,
            )
            for kept in (True, False)
            for escaped in (True, False)
            for late in (True, False)
        ]
        out.append(
            [
                now.target,
                now.carried_debt,
                now.carried_credit,
                now.pages,
                now.required,
                now.behind,
                now.finished_books,
                now.pages_today,
                now.days_left,
                now.ask.required,
                now.ask.bonus,
                now.ask.bonus_at,
                now.ask.debt_unplaced,
                now.ask.debt_per_day,
                now.ask.debt_days,
                locks,
            ]
        )
    return out


print(json.dumps(sessions() if job["do"] == "sessions" else pace()))
