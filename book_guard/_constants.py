# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The rules, as numbers. Every threshold the spec fixed lives here once."""

from __future__ import annotations

from datetime import date, time, timedelta
from typing import Final

GATE_START_DATE: Final = date(2026, 10, 1)
"""No lock and no debt before this. September is never owed."""

PACE_START_DATE: Final = date(2026, 10, 2)
"""The first day with a page quota: the weekly pace was set on this day, so
2026-10-01 (gated, but before the quotas existed) owes nothing."""

WORKDAY_PAGES: Final = 20
OFFDAY_PAGES: Final = 40
"""Before :data:`QUOTA_SWITCH_DATE`: each counted (non-free) day's weight,
:data:`WORKDAY_PAGES` on ``freedays.WORKDAYS`` (Tue-Thu), :data:`OFFDAY_PAGES`
on Fri-Mon. The month's :data:`MONTHLY_PAGES` was split over its counted days
in this 20:40 ratio; days before the switch keep those quotas."""

QUOTA_SWITCH_DATE: Final = date(2026, 10, 12)
"""From this day (a Monday) the month is split by :data:`MIDWEEK_WEIGHT`,
:data:`EDGE_WEIGHT` and :data:`WEEKEND_WEIGHT`, surplus comes off Mon-Fri,
debt goes onto weekends, and the day's bonus is earned by reading the day's
requirement. The line at its start is the old plan's line exactly: the rest
of October's target is re-split over Oct 12-31, nothing jumps."""

RESPLIT_DATE: Final = date(2026, 10, 18)
"""From this day (a Sunday) one number per day decides everything: each
morning what is left of the month's target (less the pages read) is re-split
by weight over the days left that are not sick, today included, so a
surplus lowers and a debt raises every later day alike, weekends capped.
Today's share is today's requirement: reading it is on pace, opens the lock
and earns the hour. The lock goes on only for a day whose yesterday missed
its requirement; the 20-page pass and the weekend-only debt are gone."""

LOCK_SLOT: Final = time(11, 0)
"""From this clock time (the 11:00:30 timer, or the resume hook after it) the
day's own count locks the PC until it is read, from :data:`RESPLIT_DATE` on.
A sick, free or escaped day is exempt, and a day that asks 0 never locks.
Before it the lock asks only about yesterday, as it always did."""

BANK_DATE: Final = date(2026, 12, 10)
"""From this day (a Thursday) pages read past a day's number go into a bank
instead of being spread over the month: each morning the bank pays that
day's share first, and only what the bank cannot cover is asked. A bank
bigger than the day's share asks 0 and the rest moves on to the next day,
and so on. Debt is still re-split over the days left. From the first month
that starts on or after this day, credit carried in from earlier months
starts the bank too. Days before it keep the even re-split."""

CHECK_DROP_DATE: Final = date(2026, 11, 27)
"""From this day no check page is asked for: a stop opens the summary at once.

Photos taken before it pair exactly as they always did (every session id
stays the same); from it only a photo the phone labelled ``check<N>`` (an
old app) is still claimed as a check photo, so a plain photo of a pending
session's old check page is a new start, never swallowed.
"""

MIDWEEK_WEIGHT: Final = 15
EDGE_WEIGHT: Final = 30
WEEKEND_WEIGHT: Final = 50
"""From :data:`QUOTA_SWITCH_DATE`, a counted day's weight: Tue/Wed/Thu 15,
Mon/Fri 30, Sat/Sun 50. Only the ratio matters: each month's target is
rescaled over its counted days (weekends capped at :data:`WEEKEND_CAP_PAGES`)."""

WEEKEND_CAP_PAGES: Final = 60
"""No Sat/Sun asks for more than this, base quota plus debt. A month whose
rescale would push its weekends higher pins them at 60 and spreads the rest
over Mon-Fri (still 15:30); debt that no weekend can hold carries into the
next month through the year balance."""

MONTHLY_PAGES: Final = 1000
"""Each month's goal from :data:`MONTHLY_GOAL_START`, before the year's carry,
except the pool months (:data:`POOL_MONTHS`), which get their pool share."""

MONTHLY_GOAL_START: Final = date(2026, 10, 1)
"""The first month at :data:`MONTHLY_PAGES`: October 2026 itself, switched on
2026-10-10 at the reader's request (the line rose by 8 pages that day)."""

POOL_PAGES: Final = 10000
"""The yearly pool, shared out over the year's days for :data:`POOL_MONTHS`:
each of those months gets ``POOL_PAGES * days_in_month // POOL_DAYS`` as its
goal, rounded down (see :func:`book_guard._pace.month_goal`). The pages the
rounding leaves over stay in the year balance."""

POOL_DAYS: Final = 365

POOL_MONTHS: Final = (date(2026, 10, 1), date(2026, 11, 1), date(2026, 12, 1))
"""The months of the pool (October 2026 is the first day of the gate). Later
months keep :data:`MONTHLY_PAGES`."""

DAILY_PASS_PAGES: Final = 20
"""Pages credited on one day (summed across sessions, by the day the reading
ended) that open the lock for the rest of that day even while behind the
pace line: reading anything beats reading nothing. It clears the lock only --
it earns no bonus; the debt stays, on the month's remaining weekends."""

MIN_SECONDS_PER_PAGE: Final = 35
"""A session faster than this is page-flipping, not reading. Lowered from 50
to 38 on 2026-11-18 (60 pages in 38 min, 38.2 s a page, refused as too fast),
then to 35 on 2026-11-23 (60 pages in 37 min 55 s, 37.9 s a page, refused).
It sits about 8 % under the reader's fastest real pace, so a real session a
little quicker than the last one is not refused again."""

RETAKE_SECONDS: Final = 50
"""A stop photo on the start page sooner than this is the start retaken. It
was the speed floor's number until the floor was lowered; it stays 50."""

MAX_SESSION: Final = timedelta(hours=6)
"""A start photo older than this cannot open a session with a later end
photo: a stale start would make any end photo look like hours of reading."""

MAX_UPLOAD_DELAY: Final = timedelta(days=7)
"""A photo uploaded more than a week after it was taken is not evidence of
the session it claims to be from. A week, not a day: the app is offline-first
and queues photos while the PC is off, and the EXIF capture time -- not the
upload -- is the session clock."""

GRADER_GRACE: Final = timedelta(minutes=5)
"""How long a summary waits when no grader answers -- Claude down or out of
usage *and* the local fallback down -- before it is credited ungraded.
Claude being down must never make the app useless (an hour was too long,
2026-10-15)."""

BONUS_MIN_PAGES: Final = 15
BONUS_MIN_MINUTES: Final = 15
"""Before :data:`QUOTA_SWITCH_DATE`: one credited session at least this big
earned the day's reading hour in screen-locker (shutdown) and
steam-backlog-enforcer (gaming). From the switch the hour is earned by the
day's credited pages reaching the day's requirement (``_bonus``)."""

PACE_BONUS_MIN_PAGES: Final = 10
PACE_BONUS_MIN_MINUTES: Final = 10
"""Before :data:`QUOTA_SWITCH_DATE`: the smaller bar for a reader on the pace
line once the session is counted."""

ESCAPES_PER_MONTH: Final = 2
"""Escape-hatch uses allowed per calendar month. An escape forgives the day's
lock; it credits no pages, so the pace deficit stands."""

ESCAPE_PHRASE: Final = (
    "I am skipping my reading today and I accept that the pages still count "
    "against this month"
)

RANK_BOOK_GUARD: Final = 175
"""gatelock arbitration rank: right below the workout lock (200), above every
other guard (``DOCS-lock-order.md``). A literal, so no gatelock release."""

POLL_INTERVAL_MS: Final = 30_000
"""How often the lock re-reads the inbox and the ledger."""

UPLOAD_SETTLE_SECONDS: Final = 5.0
"""A photo modified more recently than this may still be uploading."""

CLAUDE_TIMEOUT_SECONDS: Final = 60
"""One Claude call's cap (240 until 2026-11-27): a grade takes ~11 s, and
anything slower is an outage the local model answers instead."""
