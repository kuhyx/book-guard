# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A book read in the app to its very end: all pages, and no page past the last.

The map puts the story's end one past the last page (the first page not
read). That number counts the pages; it is never shown or recorded.
"""

from __future__ import annotations

from datetime import timedelta
import json
from typing import TYPE_CHECKING

import pytest

from book_guard import _ebook_sessions, _ledger
from book_guard._actions import process
from book_guard._ebook import load_map
from book_guard._ebook_credit import joined
from book_guard._library import write_library
from book_guard._pictos import _span
from book_guard._render import session_line
from book_guard._session_files import detail
from book_guard._state_json import to_json
from book_guard.tests._ebook_flow import NOW, map_book, send_session
from book_guard.tests._ebook_helpers import middle
from book_guard.tests._flow_helpers import ISBN13

if TYPE_CHECKING:
    from book_guard._paths import Paths

LAST = 120
ONE = "session:ebook-abcdef0123456789"


@pytest.fixture
def mapped(bg_paths: Paths) -> Paths:
    """A registered book of 120 pages with its ebook indexed."""
    return map_book(bg_paths)


def story_end(paths: Paths) -> int:
    """Where the app says a read to the bottom stops."""
    found = load_map(paths, ISBN13)
    assert found is not None
    assert found.pages.page_at(found.pages.end) == LAST + 1
    return found.pages.end


def test_read_to_the_end_shows_the_last_page_and_finishes_the_book(
    mapped: Paths,
) -> None:
    answer = send_session(
        mapped, start_offset=middle(110), end_offset=story_end(mapped)
    )
    assert answer.ok
    assert answer.data["end_page"] == LAST
    assert answer.data["pages"] == 11  # 110 to 120
    _result, snap = process(mapped)
    (view,) = [v for v in snap.sessions if v.session.estimated]
    assert f"p. 110-{LAST} (11 p" in session_line(view)
    assert _span(view.session) == f"≈110-{LAST}"
    assert detail(view)["end_page"] == LAST
    state = to_json(mapped, snap)
    assert state["book"]["latest_page"] == LAST
    (session,) = [s for s in state["sessions"] if s["estimated"]]
    assert (session["end_page"], session["pages"]) == (LAST, 11)
    (row,) = _ledger.load(mapped.ledger, mapped.key_file).verdicts()[ONE]
    assert (row.detail["end_page"], row.amount) == (str(LAST), 11)
    write_library(mapped, snap)
    (book,) = json.loads(mapped.library_file.read_text("utf-8"))["books"]
    assert book["last_page_read"] == LAST
    assert book["status"] == "finished"


def test_a_joined_read_keeps_the_last_page(mapped: Paths) -> None:
    assert send_session(mapped, end_offset=middle(110)).ok
    # As stored before the last page was kept with each read.
    rows = json.loads(mapped.ebook_sessions.read_text("utf-8"))
    del rows["sessions"][0]["last_page"]
    mapped.ebook_sessions.write_text(json.dumps(rows), encoding="utf-8")
    start = NOW - timedelta(minutes=55)
    assert send_session(
        mapped,
        session="0123456789abcdef",
        start_offset=middle(110),
        end_offset=story_end(mapped),
        started_at=start.isoformat(),
        ended_at=(start + timedelta(minutes=20)).isoformat(),
    ).ok
    (whole,) = joined(_ebook_sessions.sessions(mapped))
    assert whole.pages == LAST + 1 - 40
    assert whole.shown_end == LAST
