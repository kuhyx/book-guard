# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""From the bank: pages read past a day's number pay the next days first."""

from __future__ import annotations

from datetime import date, timedelta
from fractions import Fraction

from book_guard import _pace
from book_guard._constants import BANK_DATE, WEEKEND_CAP_PAGES
from book_guard._ledger import EASE, Entry, Ledger
from book_guard._pace import month_goal
from book_guard._resplit import _draw
from book_guard.tests.test_core_pace import _credit, _never

_THU = BANK_DATE  # Thu 2026-12-10
_FRI = _THU + timedelta(days=1)
_SAT = _THU + timedelta(days=2)
_SUN = _THU + timedelta(days=3)
_MON = _THU + timedelta(days=4)


def _ledger(*rows: Entry) -> Ledger:
    """October and November read in full at their pool goals, then 300 pages
    of December before the bank."""
    return Ledger(
        [
            _credit("2026-10-15", month_goal(date(2026, 10, 1))),
            _credit("2026-11-15", month_goal(date(2026, 11, 1))),
            _credit("2026-12-09", 300),
            *rows,
        ]
    )


def _on(ledger: Ledger, day: date, sick: frozenset[date] = frozenset()) -> _pace.Pace:
    return _pace.compute_pace(ledger, day, _never, sick=sick)


def _asked_today() -> int:
    return _on(_ledger(), _THU).ask.required


def _thursday(extra: int) -> Entry:
    """Thursday read its number and ``extra`` pages more."""
    return _credit(_THU.isoformat(), _asked_today() + extra)


def test_the_bank_starts_with_no_debt_and_today_unchanged() -> None:
    pace = _on(_ledger(), _THU)
    assert (pace.carried_debt, pace.carried_credit) == (0, 0)
    # Nothing banked yet: the bank's first morning asks what the split asks.
    assert pace.ask.required > 0


def test_a_surplus_comes_off_the_next_day_whole() -> None:
    met = _on(_ledger(_thursday(0)), _FRI).ask.required
    ahead = _on(_ledger(_thursday(10)), _FRI).ask.required
    assert ahead == met - 10
    # The day after keeps its number: nothing was spread onto it.
    sat_met = _on(_ledger(_thursday(0), _credit(_FRI.isoformat(), met)), _SAT)
    sat_ahead = _on(_ledger(_thursday(10), _credit(_FRI.isoformat(), ahead)), _SAT)
    assert sat_ahead.ask.required == sat_met.ask.required


def test_a_bank_bigger_than_a_day_covers_it_and_moves_on() -> None:
    rows = (_thursday(80),)
    assert _on(_ledger(*rows), _FRI).ask.required == 0
    # Friday read nothing and was kept; the bank still covers Saturday.
    friday = _on(_ledger(*rows), _FRI)
    assert friday.behind == 0
    saturday = _on(_ledger(*rows), _SAT)
    assert saturday.ask.required == 0
    # 80 pages past Thursday (December's shares: Fri 27, Sat 47): Friday's and
    # Saturday's shares come off, and Sunday asks what is left of its share.
    sunday = _on(_ledger(*rows), _SUN).ask.required
    assert 0 < sunday < WEEKEND_CAP_PAGES
    # The month's target is whole: the bank moves pages, it never forgives one.
    assert saturday.target == _on(_ledger(_thursday(0)), _SAT).target


def test_reading_below_a_banked_number_is_still_a_debt() -> None:
    met = _ledger(_thursday(10), _credit(_FRI.isoformat(), 100))
    short = _ledger(_thursday(10))
    assert _on(short, _SAT).ask.required > _on(met, _SAT).ask.required
    assert _on(short, _FRI).ask.required > 0


def test_the_bank_passes_a_sick_day() -> None:
    sick = frozenset({_SAT})
    rows = (_thursday(100),)
    assert _on(_ledger(*rows), _SAT, sick).ask.required == 0
    banked = _on(_ledger(*rows), _SUN, sick).ask.required
    spread = _on(_ledger(_thursday(0)), _SUN, sick).ask.required
    assert banked < spread


def test_an_eased_day_eases_what_the_bank_left() -> None:
    # December's Friday asks 26 here: the bank (5) and the ease (10) both fit.
    ease = Entry(f"ease:{_FRI}", EASE, _FRI.isoformat(), 10)
    met = _on(_ledger(_thursday(0)), _FRI).ask.required
    assert _on(_ledger(_thursday(5), ease), _FRI).ask.required == met - 15
    # The eased pages are owed: Monday asks more than without the ease.
    friday = _credit(_FRI.isoformat(), met - 15)
    eased = _on(_ledger(_thursday(5), ease, friday), _MON).ask.required
    plain = _ledger(_thursday(5), _credit(_FRI.isoformat(), met - 5))
    assert eased > _on(plain, _MON).ask.required


def test_credit_carried_into_a_banking_month_opens_its_bank() -> None:
    # December read 400 pages past its goal (849, with 300 read on the 9th):
    # January takes all of it.
    december = month_goal(date(2026, 12, 1))
    ledger = _ledger(_credit("2026-12-20", december + 400 - 300))
    jan1 = _on(ledger, date(2027, 1, 1))
    assert jan1.carried_credit == 400
    assert (jan1.ask.required, jan1.behind) == (0, 0)
    # Day after day the bank pays, until it runs out on some later day.
    asks = [
        _on(ledger, date(2027, 1, 1) + timedelta(days=i)).ask.required
        for i in range(14)
    ]
    assert asks[:12] == [0] * 12
    assert asks[-1] > 0


def test_credit_carried_into_december_is_still_spread() -> None:
    # December began before the bank: its carried credit lowers every day.
    ledger = Ledger(
        [
            _credit("2026-10-15", month_goal(date(2026, 10, 1))),
            _credit("2026-11-15", month_goal(date(2026, 11, 1)) + 200),
        ]
    )
    dec1 = _on(ledger, date(2026, 12, 1))
    assert dec1.carried_credit == 200
    assert dec1.ask.required > 0


def test_the_bank_pays_days_in_order_then_what_found_no_day() -> None:
    sat, sun = date(2027, 1, 30), date(2027, 1, 31)
    shares = {sun: Fraction(60), sat: Fraction(60)}
    assert _draw(shares, Fraction(30), Fraction(70)) == (
        {sat: Fraction(0), sun: Fraction(50)},
        Fraction(30),
    )
    assert _draw(shares, Fraction(30), Fraction(130)) == (
        {sat: Fraction(0), sun: Fraction(0)},
        Fraction(20),
    )
    assert _draw(shares, Fraction(30), Fraction(500)) == (
        {sat: Fraction(0), sun: Fraction(0)},
        Fraction(0),
    )
    assert _draw(shares, Fraction(5), Fraction(0)) == (shares, Fraction(5))
