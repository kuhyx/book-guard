# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Ledger rows as crdt_sync records, and back.

One record per row, its id the row's ``entry_id``. The one field, ``entry``,
is the signed part of the row as JSON **without the hmac**: each PC signs
with its own key, so a signature means nothing on another PC, and without it
two PCs make the same bytes for the same row. The clock stamp comes from the
row's own ``created_at`` and ``device``, never from the wall clock, so a
ledger that did not change is pushed as the same text.
"""

from __future__ import annotations

from datetime import datetime
import json
import logging
from typing import TYPE_CHECKING, Final

from crdt_sync import Hlc, Record

from book_guard._ledger import Entry

if TYPE_CHECKING:
    from crdt_sync import Log

    from book_guard._ledger import Ledger

_logger: Final = logging.getLogger(__name__)

FIELD: Final = "entry"


def _stamp(entry: Entry) -> Hlc:
    """The row's clock stamp; the epoch for a ``created_at`` that does not parse."""
    try:
        millis = int(datetime.fromisoformat(entry.created_at).timestamp() * 1000)
    except ValueError:
        _logger.warning(
            "ledger row %r has no readable created_at (%r); synced at the epoch",
            entry.entry_id,
            entry.created_at,
        )
        millis = 0
    return Hlc(wall_time_ms=millis, counter=0, node_id=entry.device)


def records(ledger: Ledger) -> Log:
    """Every verified row as one record."""
    return {
        entry.entry_id: Record(
            id=entry.entry_id,
            fields={
                FIELD: (json.dumps(entry.payload(), sort_keys=True), _stamp(entry))
            },
        )
        for entry in ledger.entries
    }


def _entry(text: object) -> Entry:
    """A record's value as a row.

    Raises:
        ValueError: The value is not a row (also for a wrong type or a key
            that is missing).
    """
    try:
        row = json.loads(str(text))
        return Entry(
            entry_id=str(row["entry_id"]),
            kind=str(row["kind"]),
            day=str(row["day"]),
            amount=int(row["amount"]),
            detail={str(k): str(v) for k, v in dict(row["detail"]).items()},
            created_at=str(row["created_at"]),
            device=str(row["device"]),
        )
    except (KeyError, TypeError) as exc:
        msg = f"not a ledger row: {exc!r}"
        raise ValueError(msg) from exc


def entries(log: Log) -> list[Entry]:
    """The rows a merged log holds; a record that is no row is named and left out."""
    found = []
    for record in log.values():
        field = record.fields.get(FIELD)
        if record.deleted or field is None:
            # The ledger only grows: no PC deletes a row, so this is not ours.
            _logger.warning(
                "sync record %r is deleted or has no row; left out", record.id
            )
            continue
        try:
            found.append(_entry(field[0]))
        except ValueError as exc:
            _logger.warning("sync record %r left out: %s", record.id, exc)
    return found
