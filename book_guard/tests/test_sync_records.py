# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Ledger rows as crdt_sync records, and back."""

from __future__ import annotations

from datetime import UTC, datetime
import json
from typing import TYPE_CHECKING

from crdt_sync import Hlc, Record, dump_log
import pytest

from book_guard._ledger import CREDIT, Entry, Ledger
from book_guard._sync_records import FIELD, entries, records

if TYPE_CHECKING:
    from crdt_sync import Log

ROW = Entry(
    "session:1",
    CREDIT,
    "2026-12-22",
    30,
    {"ended_at": "1798000000"},
    "2026-12-22T18:00:00+00:00",
    "pc-a",
)
STAMP = Hlc(wall_time_ms=0, counter=0, node_id="pc-a")


def _log(record_id: str, value: object, *, deleted: bool = False) -> Log:
    fields = {FIELD: (value, STAMP)} if value is not None else {}
    record = Record(id=record_id, fields=fields, deleted=deleted, deleted_hlc=None)
    return {record_id: record}


def test_a_row_comes_back_as_it_went() -> None:
    log = records(Ledger([ROW]))
    assert list(log) == ["session:1"]
    value, stamp = log["session:1"].fields[FIELD]
    assert "hmac" not in json.loads(value)  # a signature means nothing elsewhere
    made = datetime(2026, 12, 22, 18, tzinfo=UTC)  # the row's own time and PC
    millis = int(made.timestamp() * 1000)
    assert stamp == Hlc(wall_time_ms=millis, counter=0, node_id="pc-a")
    assert entries(log) == [ROW]


def test_the_same_rows_make_the_same_bytes() -> None:
    """The stamp is the row's own time: an unchanged ledger is not pushed again."""
    assert dump_log(records(Ledger([ROW]))) == dump_log(records(Ledger([ROW])))


def test_a_row_with_no_time_is_synced_at_the_epoch(
    caplog: pytest.LogCaptureFixture,
) -> None:
    legacy = Entry("legacy", CREDIT, "2026-10-01", 5, created_at="long ago")
    log = records(Ledger([legacy]))
    assert log["legacy"].fields[FIELD][1].wall_time_ms == 0
    assert "synced at the epoch" in caplog.text
    assert entries(log) == [legacy]


@pytest.mark.parametrize(
    "value",
    [
        "not json",
        "[1, 2]",
        '{"entry_id": "x"}',
        json.dumps({**ROW.payload(), "amount": "many"}),
        json.dumps({**ROW.payload(), "detail": 5}),
    ],
)
def test_a_record_that_is_no_row_is_named_and_left_out(
    value: str, caplog: pytest.LogCaptureFixture
) -> None:
    assert entries(_log("odd", value)) == []
    assert "'odd' left out" in caplog.text


def test_a_deleted_record_or_one_with_no_row_is_left_out(
    caplog: pytest.LogCaptureFixture,
) -> None:
    value = json.dumps(ROW.payload())
    assert entries(_log("gone", value, deleted=True)) == []
    assert entries(_log("bare", None)) == []
    assert "'gone' is deleted or has no row" in caplog.text
    assert "'bare' is deleted or has no row" in caplog.text
