# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""From :data:`RESPLIT_DATE`: each morning splits what is left of the month.

What is left is the target net of carried credit, less the pages read
before that morning; it is split by weight over the counted days from that
morning on that are not sick (weekends capped,
:func:`book_guard._quotas.split`), and the morning's own share is the day's
one number. A sick day asks nothing and has no weight, so its share is owed
by the days left -- the month's target never shrinks for it -- and the share
a sick day before the resplit was excused under the old rules is owed again
from the resplit's morning. Each day then absorbs its own deviation
(:attr:`MonthPlan.extra`: read minus asked, a debt negative), so the line at
every morning is exactly the pages read and the next morning re-splits the
difference. An eased day (:mod:`book_guard._ease`) asks its share less the
eased pages, and what it did not ask is split by the next morning like any
unread page. The days after the last known one keep its split: the
projection that every day reads its number.

From :data:`~book_guard._constants.BANK_DATE` a surplus is banked instead of
spread: each morning splits what is left as if the banked pages were not
read, and the bank pays the shares day by day in order -- a day it covers
whole asks 0 and the rest moves on to the next day. A debt is still split
over the days left. A month that banks from its first day opens its bank
with the credit carried in from earlier months.
"""

from __future__ import annotations

from datetime import timedelta
from fractions import Fraction
from typing import TYPE_CHECKING

from book_guard._quotas import split

if TYPE_CHECKING:
    from datetime import date

    from book_guard._plan import MonthInput, MonthPlan


def _start_clean(plan: MonthPlan, month: MonthInput, start: date) -> int:
    """Drop the old plan from ``start`` on; return the pages read before it.

    Mid-month the old plan's line meets the pages at ``start``: the day
    before absorbs the difference, so nothing before ``start`` moves. What
    the old rules excused is owed again: :attr:`MonthPlan.excused` empties.
    """
    read = sum((p for d, p in month.pages_on.items() if d < start), 0)
    if start != month.days[0]:
        before = start - timedelta(days=1)
        moved = plan.extra.get(before, Fraction(0))
        plan.extra[before] = moved + read - plan.line_before(start)
    for day in [d for d in plan.quotas if d >= start]:
        del plan.quotas[day]
    plan.excused.clear()
    return read


def resplit_mornings(
    plan: MonthPlan,
    month: MonthInput,
    start: date,
    until: date,
    bank: date | None = None,
) -> None:
    """Every morning from ``start`` through ``until``, into ``plan``.

    From ``bank`` (``None``: never) the pages read past a day's number are
    banked: the next mornings' shares are split as if they were not read,
    and the bank pays them in order (:func:`_draw`).
    """
    plan.resplit = start
    read = _start_clean(plan, month, start)
    net = Fraction(month.target) - month.credit
    banked = Fraction(0)
    if bank is not None and bank <= start == month.days[0]:
        # The whole month banks: the carried credit is its opening bank.
        banked = month.credit
    quotas: dict[date, Fraction] = {}
    for day in [d for d in month.days if start <= d <= until]:
        left = net - read
        rest = [d for d in month.counted if d >= day and d not in month.sick]
        shares, unspread = split(max(left + banked, Fraction(0)), rest)
        quotas, plan.unspread = _draw(shares, unspread, banked)
        plan.leftover = max(-left, Fraction(0))
        ask = quotas.get(day, Fraction(0))
        banked -= shares.get(day, Fraction(0)) - ask
        eased = min(Fraction(month.eased.get(day, 0)), ask)
        if eased:
            ask -= eased
            quotas[day] = ask
            if day == until:
                # Only a day the bank did not cover asks: none is left after it.
                quotas, plan.unspread = _after_eased(left, ask, day, rest)
        if day in quotas:
            plan.quotas[day] = ask
        pages = month.pages_on.get(day, 0)
        if day < until:
            plan.extra[day] = pages - ask
            if bank is not None and day >= bank:
                banked += max(pages - ask, Fraction(0))
        read += pages
    plan.quotas.update({d: q for d, q in quotas.items() if d > until})


def _draw(
    shares: dict[date, Fraction], unspread: Fraction, banked: Fraction
) -> tuple[dict[date, Fraction], Fraction]:
    """The bank pays ``shares`` day by day in order, then what found no day.

    A day the bank covers whole asks 0 and the rest goes on to the next day.
    With nothing banked the shares come back unchanged.
    """
    quotas: dict[date, Fraction] = {}
    for day in sorted(shares):
        paid = min(banked, shares[day])
        quotas[day] = shares[day] - paid
        banked -= paid
    return quotas, max(unspread - banked, Fraction(0))


def _after_eased(
    left: Fraction, ask: Fraction, day: date, rest: list[date]
) -> tuple[dict[date, Fraction], Fraction]:
    """The projection past an eased last known day: it reads ``ask``, the rest owe more.

    Without it the days after would keep the split that assumed the full share
    read, and the month's target would shrink by the eased pages.
    """
    later, unspread = split(left - ask, [d for d in rest if d > day])
    return {day: ask, **later}, unspread
