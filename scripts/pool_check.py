# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The pool check: October, November and December 2026 share 10,000 pages.

    time python3 -m scripts.pool_check      # from the repo root

Prints the three monthly goals and their sum, the 15/30/50 weights and the
60-page weekend cap, and today's quota twice: for a fixed injected day in
October 2026 and for the real current day, which is printed only.

The injected day is 2026-10-19, after the resplit (2026-10-18): before it
the app shows the old fixed rule, not the pool quota. Its quota is checked
two ways, both against the same pinned number: the planner's own answer for
an empty ledger, and ``book-guard ask --date`` run in an empty
``BOOK_GUARD_ROOT`` sandbox (what the user is shown).

Exits 1 and prints FAIL when a pinned number is off. The sum must be exactly
2519: each month is rounded down and the year balance absorbs the rest.
"""

from __future__ import annotations

from datetime import date, datetime
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from typing import TYPE_CHECKING

import freedays

from book_guard._constants import (
    EDGE_WEIGHT,
    MIDWEEK_WEIGHT,
    POOL_MONTHS,
    WEEKEND_CAP_PAGES,
    WEEKEND_WEIGHT,
)
from book_guard._ledger import Ledger
from book_guard._pace import compute_pace, month_goal
from book_guard._paths import paths
from book_guard._state import snapshot

if TYPE_CHECKING:
    from collections.abc import Sequence

PINNED_GOALS = {10: 849, 11: 821, 12: 849}
PINNED_SUM = 2519
PINNED_WEIGHTS = (15, 30, 50)
PINNED_CAP = 60
INJECTED_DAY = date(2026, 10, 19)  # a Monday, after the 2026-10-18 resplit
PINNED_QUOTA = 96
REPO_ROOT = Path(__file__).resolve().parent.parent
_REQUIREMENT = re.compile(r"requirement: (\d+) pages")


def _say(text: str) -> None:
    sys.stdout.write(text + "\n")


def _line(label: str, got: object, want: object) -> bool:
    ok = got == want
    _say(f"  {label:<34} {got!s:>6}  (expected {want}) {'ok' if ok else 'MISMATCH'}")
    return ok


def _ask_quota(day: date) -> int | None:
    """The requirement ``book-guard ask`` prints for ``day`` on an empty ledger."""
    with tempfile.TemporaryDirectory() as root:
        env = {**os.environ, "BOOK_GUARD_ROOT": root}
        out = subprocess.run(
            [sys.executable, "-m", "book_guard", "ask", "--date", day.isoformat()],
            cwd=REPO_ROOT,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        ).stdout
    found = _REQUIREMENT.search(out)
    return int(found.group(1)) if found else None


def main(argv: Sequence[str] = ()) -> int:
    """Run the checks; 0 when every pinned number matches, else 1."""
    del argv
    _say("pool 2026: 10000 pages over 365 days, each month rounded down")
    ok = True
    for first in POOL_MONTHS:
        ok &= _line(
            f"goal {first:%Y-%m} ({first:%B})",
            month_goal(first),
            PINNED_GOALS[first.month],
        )
    total = sum(month_goal(first) for first in POOL_MONTHS)
    ok &= _line("sum Oct-Dec", total, PINNED_SUM)
    weights = (MIDWEEK_WEIGHT, EDGE_WEIGHT, WEEKEND_WEIGHT)
    ok &= _line("weights midweek/edge/weekend", weights, PINNED_WEIGHTS)
    ok &= _line("weekend cap (pages)", WEEKEND_CAP_PAGES, PINNED_CAP)

    planned = compute_pace(
        Ledger([]), INJECTED_DAY, freedays.is_free_day, sick=frozenset()
    ).ask.required
    ok &= _line(f"quota {INJECTED_DAY} (planner)", planned, PINNED_QUOTA)
    ok &= _line(
        f"quota {INJECTED_DAY} (book-guard ask)",
        _ask_quota(INJECTED_DAY),
        PINNED_QUOTA,
    )

    now = datetime.now().astimezone()
    today = snapshot(paths(), now=now).pace.ask.required
    _say(f"  quota today {now:%Y-%m-%d} (real ledger, printed, not checked): {today}")
    _say("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
