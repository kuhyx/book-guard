# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The ledger on every PC: pushed to Firebase and merged from it (crdt_sync).

kuhy, 2026-12-23: a second PC had an empty ledger, so its lock asked for
pages the main PC already held. Now each PC pushes its verified rows and
takes the rows of the others: ``book-guard sync``, which is the one job of
``book-guard-sync.service``. The inbox pass and a grade run only start that
unit (photos first: no pass waits on the network), so a lock that polls
opens by itself about a minute after another PC credits the pages. The gate
syncs once itself before it decides.

* **One record per row**, never a balance: rows only grow, and every number
  is derived from the rows that are there (:mod:`book_guard._sync_records`).
* **A row from another PC is signed again here.** Each PC has its own
  ``/etc/workout-locker/hmac.key``, so a foreign signature can not verify;
  :func:`book_guard._ledger.merge` signs the row with this PC's key, keeps
  its id, day, amount, detail, ``created_at`` and ``device``, and puts it at
  its time in the file. The trust is in the channel: each row is sealed with
  the shared crdt-sync passphrase (``book-guard-sync/devices-e2e``), and a PC
  that can not unlock it does not sync. As for every crdt-sync app, a row's
  id and time stamp stay readable to the account; its content does not.
* **The sync never decides the gate.** Every failure is a warning and a
  :class:`SyncResult`; the gate then judges the local file as before.
* **A sandbox never syncs** (``BOOK_GUARD_ROOT``): a demo ledger must not
  reach the real one.
"""

from __future__ import annotations

from dataclasses import dataclass
import logging
import os
from typing import TYPE_CHECKING, Final

import crdt_sync
from crdt_sync import (
    ConfigError,
    E2eLockedError,
    FileSyncStateStore,
    FirebaseAuthError,
    LogCodec,
    RemoteSyncError,
    RevisionTracking,
    SyncTarget,
    dump_log,
    load_device_identity,
    load_log,
    open_encrypted_client,
    sync_log,
)

from book_guard import _ledger, _paths, _sync_auth
from book_guard._flock import exclusive
from book_guard._publish import write_next_file
from book_guard._state import snapshot
from book_guard._sync_records import entries, records

if TYPE_CHECKING:
    import argparse
    from pathlib import Path

    from crdt_sync import Argon2Params, RemoteStore

    from book_guard._paths import Paths

_logger: Final = logging.getLogger(__name__)

PREFIX: Final = "book-guard-sync/devices"
"""The plain prefix that never held a log; the sealed one is ``devices-e2e``."""
SYNC_UNIT: Final = "book-guard-sync.service"


@dataclass(frozen=True)
class SyncResult:
    """What one sync did: ``merged`` rows came in; ``reason`` says the rest.

    ``ok`` is false only for a failure: a PC that does not sync by design (a
    sandbox, no crdt-sync config) is fine as it is.
    """

    ok: bool
    merged: int
    reason: str


def _off(reason: str) -> SyncResult:
    return SyncResult(ok=True, merged=0, reason=reason)


def _passphrase() -> str:
    """The shared crdt-sync passphrase; empty (locked) when it can not be read."""
    try:
        return crdt_sync.PASSWORD_FILE.read_text(encoding="utf-8").strip()
    except OSError as exc:
        _logger.warning("crdt-sync passphrase unreadable: %s", type(exc).__name__)
        return ""


def _state_file(paths: Paths) -> Path:
    """What crdt_sync saw of each PC: it does not fetch one that did not change."""
    return paths.data_dir / "sync_state.json"


def _take(paths: Paths, merged: crdt_sync.Log) -> int:
    """Put in, signed with this PC's key, the merged rows the file lacks.

    Raises:
        OSError: The rows could not be written. What crdt_sync saw is then
            forgotten: it has marked the other PCs as read, and would not
            fetch their rows again until they change.
    """
    try:
        with exclusive(paths):
            return _ledger.merge(paths.ledger, paths.key_file, entries(merged))
    except OSError:
        _logger.warning("the rows of the other PCs were not written; asking again")
        _state_file(paths).unlink(missing_ok=True)
        raise


def sync_ledger(
    paths: Paths,
    *,
    client: RemoteStore | None = None,
    params: Argon2Params | None = None,
) -> SyncResult:
    """Push this PC's rows and take the others'. Never raises.

    ``client`` and ``params`` (a cheap Argon2 cost) are for tests; without a
    client the sync is off in a sandbox and on a PC with no crdt-sync config.
    """
    try:
        if client is None:
            if os.environ.get("BOOK_GUARD_ROOT"):
                return _off("a BOOK_GUARD_ROOT sandbox never syncs")
            if not crdt_sync.CONFIG_FILE.is_file():
                return _off(f"no {crdt_sync.CONFIG_FILE}: this PC does not sync")
            client = _sync_auth.connect()
        with exclusive(paths):
            local = records(_ledger.load(paths.ledger, paths.key_file))
        store, layout = open_encrypted_client(
            client,
            PREFIX,
            passphrase=_passphrase(),
            params=params,
            state_dir=paths.data_dir / "e2e",
        )
        device = load_device_identity(paths.data_dir / ".device_id").device_id
        merged = sync_log(
            SyncTarget(client=store, device_id=device, path_prefix=layout.prefix),
            local,
            LogCodec(
                encode=dump_log,
                decode=load_log,
                filename="ledger.json",
                commit_message="book-guard: update ledger",
            ),
            RevisionTracking(
                state_store=FileSyncStateStore(_state_file(paths)),
                revs_path=layout.revs_path,
            ),
        )
        added = _take(paths, merged)
    except (
        ConfigError,
        FirebaseAuthError,
        RemoteSyncError,
        E2eLockedError,
        OSError,
        ValueError,
    ) as exc:
        _logger.warning("ledger sync failed, the local file decides: %s", exc)
        return SyncResult(ok=False, merged=0, reason=f"sync failed: {exc}")
    if added:
        _logger.info("ledger sync: %d rows from other PCs", added)
    return SyncResult(
        ok=True, merged=added, reason=f"pushed {len(local)} rows, took {added}"
    )


def cmd_sync(_args: argparse.Namespace) -> int:
    """``book-guard sync``: one sync now; exit 1 only when it failed.

    New rows are published at once (NEXT.txt, the app's snapshot): the
    status must not show the old number until the next photo pass.
    """
    paths = _paths.paths()
    result = sync_ledger(paths)
    _logger.info("%s", result.reason)
    if result.merged:
        write_next_file(paths, snapshot(paths))
    return 0 if result.ok else 1
