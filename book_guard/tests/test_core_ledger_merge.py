# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""_ledger.merge: rows of another PC are signed here and put at their time."""

from __future__ import annotations

from datetime import UTC, datetime
import json
from typing import TYPE_CHECKING

import pytest

from book_guard import _books, _ledger
from book_guard._ledger import BOOK, CREDIT, ESCAPE, Entry
from book_guard.tests._sync_helpers import good_ids, raw_ids

if TYPE_CHECKING:
    from book_guard._paths import Paths


def _row(entry_id: str, at: str, kind: str = CREDIT, amount: int = 0) -> Entry:
    return Entry(entry_id, kind, at[:10], amount, created_at=at, device="pc-a")


def _book(isbn: str, at: str) -> Entry:
    detail = {"isbn": isbn, "title": isbn, "author": "A", "pages": "300"}
    return Entry(f"book:{isbn}:{at}", BOOK, at[:10], 0, detail, at, "pc-a")


def _merge(paths: Paths, *rows: Entry) -> int:
    return _ledger.merge(paths.ledger, paths.key_file, list(rows))


def test_a_foreign_row_is_signed_with_this_pcs_key(bg_paths: Paths) -> None:
    row = _row("session:1", "2026-12-22T10:00:00+00:00", amount=30)
    assert _merge(bg_paths, row) == 1
    (stored,) = _ledger.load(bg_paths.ledger, bg_paths.key_file).entries
    assert stored == row  # id, day, amount, time and device are the maker's


def test_a_row_that_is_here_is_left_as_it_is(bg_paths: Paths) -> None:
    mine = _row("escape:2026-12-23", "2026-12-23T08:00:00+00:00", ESCAPE)
    _ledger.append(bg_paths.ledger, bg_paths.key_file, mine)
    before = bg_paths.ledger.read_bytes()
    theirs = _row("escape:2026-12-23", "2026-12-23T09:00:00+00:00", ESCAPE)
    assert _merge(bg_paths, theirs, theirs) == 0
    assert bg_paths.ledger.read_bytes() == before  # no write at all


def test_one_new_row_twice_in_a_batch_goes_in_once(bg_paths: Paths) -> None:
    row = _row("session:1", "2026-12-22T10:00:00+00:00")
    assert _merge(bg_paths, row, row) == 1
    assert raw_ids(bg_paths) == ["session:1"]


def test_rows_go_in_at_their_time(bg_paths: Paths) -> None:
    for hour in (8, 12):
        at = f"2026-12-22T{hour:02d}:00:00+00:00"
        _ledger.append(bg_paths.ledger, bg_paths.key_file, _row(f"mine:{hour}", at))
    added = _merge(
        bg_paths,
        _row("theirs:13", "2026-12-22T13:00:00+00:00"),
        _row("theirs:10", "2026-12-22T10:00:00+00:00"),
        _row("theirs:07", "2026-12-22T07:00:00+00:00"),
        _row("theirs:12", "2026-12-22T12:00:00+00:00"),
    )
    assert added == 4
    # A row made in the same second as one that is here goes after it.
    assert raw_ids(bg_paths) == [
        "theirs:07",
        "mine:8",
        "theirs:10",
        "mine:12",
        "theirs:12",
        "theirs:13",
    ]
    assert good_ids(bg_paths) == raw_ids(bg_paths)


def test_an_older_book_of_another_pc_does_not_become_the_one_read(
    bg_paths: Paths,
) -> None:
    """``current`` reads the file in order: an append would name the old book."""
    newer = _book("9780000000002", "2026-12-20T10:00:00+00:00")
    _ledger.append(bg_paths.ledger, bg_paths.key_file, newer)
    assert _merge(bg_paths, _book("9780000000001", "2026-11-01T10:00:00+00:00")) == 1
    ledger = _ledger.load(bg_paths.ledger, bg_paths.key_file)
    assert [b.isbn for b in _books.all_books(ledger)] == [
        "9780000000001",
        "9780000000002",
    ]
    read_now = _books.current(ledger)
    assert read_now is not None
    assert read_now.isbn == "9780000000002"
    then = datetime(2026, 12, 1, tzinfo=UTC)
    earlier = _books.book_at(ledger, then)
    assert earlier is not None
    assert earlier.isbn == "9780000000001"


def test_a_row_with_no_time_goes_last_and_moves_nothing(
    bg_paths: Paths, caplog: pytest.LogCaptureFixture
) -> None:
    key = bg_paths.key_file
    _ledger.append(bg_paths.ledger, key, _row("mine:legacy", "long ago"))
    _ledger.append(bg_paths.ledger, key, _row("mine:1", "2026-12-22T08:00"))
    added = _merge(
        bg_paths,
        _row("theirs:odd", "not a time"),
        _row("theirs:0", "2026-12-21T08:00:00+00:00"),
    )
    assert added == 2
    assert raw_ids(bg_paths) == ["mine:legacy", "theirs:0", "mine:1", "theirs:odd"]
    assert "no readable created_at" in caplog.text


def test_rows_the_key_can_not_verify_stay_where_they_are(bg_paths: Paths) -> None:
    forged = {"entry_id": "forged", "kind": CREDIT, "hmac": "00"}
    bg_paths.ledger.parent.mkdir(parents=True)
    body = {"version": 1, "entries": [forged, "not a row"]}
    bg_paths.ledger.write_text(json.dumps(body), encoding="utf-8")
    added = _merge(
        bg_paths,
        _row("forged", "2026-12-22T08:00:00+00:00"),
        _row("theirs:1", "2026-12-22T08:00:00+00:00"),
    )
    assert added == 1  # the forged id is taken: evidence is not replaced
    rows = json.loads(bg_paths.ledger.read_text(encoding="utf-8"))["entries"]
    assert rows[:2] == [forged, "not a row"]
    assert good_ids(bg_paths) == ["theirs:1"]


def test_no_key_no_write(bg_paths: Paths) -> None:
    _ledger.append(bg_paths.ledger, bg_paths.key_file, _row("mine:1", "2026-12-22"))
    before = bg_paths.ledger.read_bytes()
    missing = bg_paths.data_dir / "no.key"
    row = _row("theirs:1", "2026-12-22T08:00:00+00:00")
    with pytest.raises(OSError, match="unreadable"):
        _ledger.merge(bg_paths.ledger, missing, [row])
    assert bg_paths.ledger.read_bytes() == before
