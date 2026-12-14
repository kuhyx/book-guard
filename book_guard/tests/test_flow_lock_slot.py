# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The 11:00 slot (LOCK_SLOT): today's own unread count locks the PC.

Every credit here is stamped with the moment it was recorded (``created_at``),
because :func:`book_guard._state.snapshot` with an injected clock sees only
the rows recorded by then.
"""

from __future__ import annotations

from datetime import date, datetime, time, timedelta
from typing import TYPE_CHECKING

import pytest

from book_guard import _cli, _ledger
from book_guard._ask import Ask
from book_guard._daily_lock import one_number
from book_guard._ledger import CREDIT, ESCAPE, Entry
from book_guard._pace import Pace
from book_guard._state import snapshot

if TYPE_CHECKING:
    from book_guard._paths import Paths

_SUN = date(2026, 10, 18)  # RESPLIT_DATE
_MON = date(2026, 10, 19)


def _never(_day: date) -> bool:
    return False


def _clock(day: date, hhmm: str) -> datetime:
    """A local moment on ``day``: the injected clock of a decision."""
    return datetime.combine(day, time.fromisoformat(hhmm)).astimezone()


def _stamp(day: date, hhmm: str) -> str:
    return _clock(day, hhmm).isoformat()


def _credit(paths: Paths, day: date, pages: int, recorded: str) -> None:
    _ledger.append(
        paths.ledger,
        paths.key_file,
        Entry(
            f"credit:{day}:{pages}:{recorded}",
            CREDIT,
            day.isoformat(),
            pages,
            created_at=recorded,
        ),
    )


def _escape(paths: Paths, day: date, recorded: str) -> None:
    _ledger.append(
        paths.ledger,
        paths.key_file,
        Entry(f"escape:{day}", ESCAPE, day.isoformat(), created_at=recorded),
    )


def _required(paths: Paths, day: date, moment: datetime) -> int:
    snap = snapshot(paths, now=moment, is_free=_never, sick=frozenset())
    return snap.pace.ask.required


def _pace(*, required: int, pages: int, pages_today: int, bonus: bool = False) -> Pace:
    return Pace(
        month=date(2026, 10, 1),
        target=1000,
        carried_debt=0,
        pages=pages,
        required=required,
        finished_books=0,
        pages_today=pages_today,
        ask=Ask(required=required, bonus=bonus, bonus_at=required),
    )


# -- the one-number table -----------------------------------------------------


def test_an_unread_count_after_the_slot_locks_even_when_yesterday_was_kept() -> None:
    pace = _pace(required=45, pages=0, pages_today=0)
    assert one_number(
        pace,
        kept_yesterday=True,
        sick=False,
        free=False,
        escaped=False,
        after_slot=True,
    ) == (True, "today's count unread at 11:00; 45 more pages today open it")


def test_before_the_slot_yesterday_alone_decides() -> None:
    pace = _pace(required=45, pages=0, pages_today=0)
    assert one_number(
        pace, kept_yesterday=True, sick=False, free=False, escaped=False
    ) == (False, "45 more pages today to stay on pace")


def test_the_count_read_after_the_slot_is_not_locked() -> None:
    pace = _pace(required=45, pages=45, pages_today=45)
    assert one_number(
        pace,
        kept_yesterday=True,
        sick=False,
        free=False,
        escaped=False,
        after_slot=True,
    ) == (False, "on pace")


def test_the_bonus_keeps_the_count_after_the_slot() -> None:
    pace = _pace(required=45, pages=5, pages_today=5, bonus=True)
    locked, _ = one_number(
        pace,
        kept_yesterday=True,
        sick=False,
        free=False,
        escaped=False,
        after_slot=True,
    )
    assert locked is False


def test_a_day_asking_nothing_never_locks_at_the_slot() -> None:
    pace = _pace(required=0, pages=0, pages_today=0)
    assert one_number(
        pace,
        kept_yesterday=False,
        sick=False,
        free=False,
        escaped=False,
        after_slot=True,
    ) == (False, "on pace")


def test_a_day_on_pace_with_an_unread_count_still_locks_after_the_slot() -> None:
    # behind == 0 (reading ahead covers the line) but today's own count is unread.
    pace = _pace(required=10, pages=10, pages_today=0)
    assert pace.behind == 0
    assert one_number(
        pace, kept_yesterday=True, sick=False, free=False, escaped=False
    ) == (False, "on pace")
    assert one_number(
        pace,
        kept_yesterday=True,
        sick=False,
        free=False,
        escaped=False,
        after_slot=True,
    ) == (True, "today's count unread at 11:00; 10 more pages today open it")


def test_sick_free_and_escaped_days_are_exempt_at_the_slot() -> None:
    pace = _pace(required=45, pages=0, pages_today=0)
    assert one_number(
        pace,
        kept_yesterday=False,
        sick=True,
        free=False,
        escaped=False,
        after_slot=True,
    ) == (False, "today is a sick day")
    assert one_number(
        pace,
        kept_yesterday=False,
        sick=False,
        free=True,
        escaped=False,
        after_slot=True,
    ) == (False, "today is a free day")
    assert one_number(
        pace,
        kept_yesterday=False,
        sick=False,
        free=False,
        escaped=True,
        after_slot=True,
    ) == (False, "today's lock was skipped with the escape hatch")


# -- the snapshot at an injected clock -----------------------------------------


def test_sick_yesterday_then_an_unread_today_locks_at_1100_31(bg_paths: Paths) -> None:
    sick = frozenset({_SUN})
    snap = snapshot(bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=sick)
    required = snap.pace.ask.required
    assert required > 0
    assert (snap.locked, snap.reason) == (
        True,
        f"today's count unread at 11:00; {required} more pages today open it",
    )


def test_before_1100_the_old_verdict_holds(bg_paths: Paths) -> None:
    snap = snapshot(
        bg_paths,
        now=_clock(_MON, "10:59:30"),
        is_free=_never,
        sick=frozenset({_SUN}),
    )
    assert snap.locked is False
    assert snap.reason.endswith("to stay on pace")


def test_the_slot_is_at_1100_not_before(bg_paths: Paths) -> None:
    at_slot = snapshot(
        bg_paths, now=_clock(_MON, "11:00:00"), is_free=_never, sick=frozenset({_SUN})
    )
    assert at_slot.locked is True


def test_a_count_read_before_the_slot_releases_it(bg_paths: Paths) -> None:
    need = _required(bg_paths, _MON, _clock(_MON, "09:00"))
    _credit(bg_paths, _MON, need, _stamp(_MON, "09:00"))
    snap = snapshot(
        bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=frozenset({_SUN})
    )
    assert (snap.locked, snap.reason) == (False, "on pace")


def test_a_count_recorded_after_the_clock_is_not_seen(bg_paths: Paths) -> None:
    need = _required(bg_paths, _MON, _clock(_MON, "09:00"))
    _credit(bg_paths, _MON, need, _stamp(_MON, "19:36"))
    snap = snapshot(
        bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=frozenset({_SUN})
    )
    assert snap.locked is True
    assert snap.pace.pages_today == 0


def test_a_sick_today_is_exempt(bg_paths: Paths) -> None:
    snap = snapshot(
        bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=frozenset({_MON})
    )
    assert (snap.locked, snap.reason) == (False, "today is a sick day")


def test_a_free_today_is_exempt(bg_paths: Paths) -> None:
    snap = snapshot(
        bg_paths,
        now=_clock(_MON, "11:00:31"),
        is_free=lambda d: d == _MON,
        sick=frozenset(),
    )
    assert (snap.locked, snap.reason) == (False, "today is a free day")


def test_an_escape_used_today_exempts_it_from_the_slot(bg_paths: Paths) -> None:
    _escape(bg_paths, _MON, _stamp(_MON, "10:00"))
    snap = snapshot(
        bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=frozenset({_SUN})
    )
    assert (snap.locked, snap.reason) == (
        False,
        "today's lock was skipped with the escape hatch",
    )


def test_an_escape_used_after_the_clock_does_not_count_yet(bg_paths: Paths) -> None:
    _escape(bg_paths, _MON, _stamp(_MON, "12:00"))
    snap = snapshot(
        bg_paths, now=_clock(_MON, "11:00:31"), is_free=_never, sick=frozenset({_SUN})
    )
    assert snap.locked is True


def test_a_day_without_a_clock_keeps_the_old_rules(bg_paths: Paths) -> None:
    snap = snapshot(bg_paths, today=_MON, is_free=_never, sick=frozenset({_SUN}))
    assert snap.locked is False
    assert snap.reason.endswith("to stay on pace")


def test_the_clock_from_a_later_day_still_decides_an_earlier_day(
    bg_paths: Paths,
) -> None:
    # A lock that runs past midnight keeps its day, and that day's slot has passed.
    snap = snapshot(
        bg_paths,
        today=_MON,
        now=_clock(_MON + timedelta(days=1), "00:00:30"),
        is_free=_never,
        sick=frozenset({_SUN}),
    )
    assert snap.locked is True


# -- the as-of rule and the CLI -------------------------------------------------


def test_as_of_keeps_rows_recorded_by_the_clock_and_legacy_rows(
    bg_paths: Paths,
) -> None:
    _credit(bg_paths, _MON, 5, _stamp(_MON, "09:00"))
    _credit(bg_paths, _MON, 7, _stamp(_MON, "20:00"))
    loaded = _ledger.load(bg_paths.ledger, bg_paths.key_file)
    # append() stamps an empty created_at, so a legacy row is built in memory.
    legacy = Entry("credit:old", CREDIT, _MON.isoformat(), 3, created_at="")
    with_legacy = _ledger.Ledger([*loaded.entries, legacy])
    kept = _ledger.as_of(with_legacy, _clock(_MON, "11:00"))
    assert sorted(e.amount for e in kept.of_kind(CREDIT)) == [3, 5]


def test_status_at_prints_the_verdict_at_the_injected_clock(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(_cli, "paths", lambda: bg_paths)
    assert _cli.main(["status", "--at", "2026-10-19", "11:00:31"]) == 0
    first = capsys.readouterr().out.splitlines()[0]
    assert first.startswith("at 2026-10-19 11:00:31: ")
    assert "not locked" in first or "locked" in first


def test_status_at_refuses_a_bad_clock(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(_cli, "paths", lambda: bg_paths)
    with pytest.raises(SystemExit, match="--at wants DAY"):
        _cli.main(["status", "--at", "tomorrow", "soon"])
