# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The ledger sync: two PCs with two keys and one remote kept in a folder."""

from __future__ import annotations

from typing import TYPE_CHECKING

import crdt_sync
import pytest

from book_guard import _cli, _ledger, _sync, _sync_auth
from book_guard._ledger import CREDIT, ESCAPE, Entry
from book_guard.tests._sync_helpers import (
    CHEAP,
    PASSPHRASE,
    DirStore,
    good_ids,
    raw_ids,
    second_pc,
)

if TYPE_CHECKING:
    from pathlib import Path

    from book_guard._paths import Paths

CREDIT_ROW = Entry(
    "session:1",
    CREDIT,
    "2026-12-22",
    30,
    {"ended_at": "1798000000", "summary": "the whale is white"},
    "2026-12-22T18:00:00+00:00",
    "pc-a",
)
ESCAPE_ROW = Entry(
    "escape:2026-12-23", ESCAPE, "2026-12-23", 0, {}, "2026-12-23T08:00:00+00:00", "b"
)


@pytest.fixture
def remote(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> DirStore:
    """An empty remote, and the passphrase both PCs share."""
    secret = tmp_path / "passphrase"
    secret.write_text(PASSPHRASE + "\n", encoding="utf-8")
    monkeypatch.setattr("crdt_sync.PASSWORD_FILE", secret)
    return DirStore(tmp_path / "remote")


def _sync_once(paths: Paths, store: DirStore) -> _sync.SyncResult:
    return _sync.sync_ledger(paths, client=store, params=CHEAP)


def _two_pcs(a: Paths, tmp_path: Path) -> Paths:
    b = second_pc(a, tmp_path)
    _ledger.append(a.ledger, a.key_file, CREDIT_ROW)
    _ledger.append(b.ledger, b.key_file, ESCAPE_ROW)
    return b


def test_each_pc_takes_the_rows_of_the_other(
    bg_paths: Paths, tmp_path: Path, remote: DirStore
) -> None:
    b = _two_pcs(bg_paths, tmp_path)
    assert _sync_once(bg_paths, remote) == _sync.SyncResult(
        ok=True, merged=0, reason="pushed 1 rows, took 0"
    )
    assert _sync_once(b, remote).merged == 1
    assert _sync_once(bg_paths, remote).merged == 1
    both = ["session:1", "escape:2026-12-23"]
    for pc in (bg_paths, b):
        assert raw_ids(pc) == both  # in time order on both
        assert good_ids(pc) == both  # each row verifies with that PC's own key
    # The row is the maker's, word for word; only the signature is this PC's.
    assert _ledger.load(b.ledger, b.key_file).entries[0] == CREDIT_ROW
    assert _ledger.load(b.ledger, bg_paths.key_file).entries == []


def test_a_sync_with_nothing_new_writes_nothing(
    bg_paths: Paths, tmp_path: Path, remote: DirStore
) -> None:
    b = _two_pcs(bg_paths, tmp_path)
    for pc in (bg_paths, b, bg_paths, b):
        _sync_once(pc, remote)
    files = {pc.ledger: pc.ledger.read_bytes() for pc in (bg_paths, b)}
    remote.puts.clear()
    for pc in (bg_paths, b):
        assert _sync_once(pc, remote).merged == 0
        assert pc.ledger.read_bytes() == files[pc.ledger]
    assert remote.puts == []  # the same rows make the same bytes: no push


def test_the_remote_holds_no_row_in_plain_text(
    bg_paths: Paths, tmp_path: Path, remote: DirStore
) -> None:
    b = _two_pcs(bg_paths, tmp_path)
    _sync_once(bg_paths, remote)
    _sync_once(b, remote)
    held = remote.text()
    assert "book-guard-sync/devices-e2e" in held
    for secret in ("the whale is white", "1798000000", '"amount"', "credit"):
        assert secret not in held
    assert remote.list_directory("book-guard-sync/devices") == []


def test_a_wrong_passphrase_takes_nothing(
    bg_paths: Paths,
    tmp_path: Path,
    remote: DirStore,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    b = _two_pcs(bg_paths, tmp_path)
    _sync_once(bg_paths, remote)
    wrong = tmp_path / "wrong"
    wrong.write_text("another passphrase", encoding="utf-8")
    monkeypatch.setattr("crdt_sync.PASSWORD_FILE", wrong)
    result = _sync_once(b, remote)
    assert not result.ok
    assert result.reason.startswith("sync failed: ")
    assert "the local file decides" in caplog.text
    assert raw_ids(b) == ["escape:2026-12-23"]


def test_no_passphrase_file_is_a_failure_not_a_crash(
    bg_paths: Paths, tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    _ledger.append(bg_paths.ledger, bg_paths.key_file, CREDIT_ROW)
    store = DirStore(tmp_path / "remote")  # conftest: the password file is missing
    result = _sync.sync_ledger(bg_paths, client=store, params=CHEAP)
    assert not result.ok
    assert "passphrase unreadable" in caplog.text
    assert store.text() == ""  # nothing went out unsealed


def test_a_corrupt_ledger_is_a_failure_and_stays_as_it_is(
    bg_paths: Paths, remote: DirStore
) -> None:
    bg_paths.ledger.parent.mkdir(parents=True)
    bg_paths.ledger.write_text("[]", encoding="utf-8")
    result = _sync_once(bg_paths, remote)
    assert not result.ok
    assert "no entries array" in result.reason
    assert bg_paths.ledger.read_text(encoding="utf-8") == "[]"
    assert remote.text() == ""


def test_rows_that_could_not_be_written_are_asked_for_again(
    bg_paths: Paths, tmp_path: Path, remote: DirStore, monkeypatch: pytest.MonkeyPatch
) -> None:
    """crdt_sync skips a PC it has seen: a failed write must not count as seen."""
    b = _two_pcs(bg_paths, tmp_path)
    _sync_once(bg_paths, remote)
    real_merge = _ledger.merge

    def disk_full(*_a: object, **_k: object) -> int:
        msg = "No space left on device"
        raise OSError(msg)

    monkeypatch.setattr(_ledger, "merge", disk_full)
    assert not _sync_once(b, remote).ok
    assert raw_ids(b) == ["escape:2026-12-23"]
    monkeypatch.setattr(_ledger, "merge", real_merge)
    assert _sync_once(b, remote).merged == 1
    assert raw_ids(b) == ["session:1", "escape:2026-12-23"]


def test_a_sandbox_never_syncs(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    config = tmp_path / "firebase.json"
    config.write_text("{}", encoding="utf-8")
    monkeypatch.setattr("crdt_sync.CONFIG_FILE", config)
    monkeypatch.setenv("BOOK_GUARD_ROOT", str(tmp_path / ".demo"))
    result = _sync.sync_ledger(bg_paths)
    assert result == _sync.SyncResult(
        ok=True, merged=0, reason="a BOOK_GUARD_ROOT sandbox never syncs"
    )


def test_a_pc_with_no_crdt_sync_config_does_not_sync(bg_paths: Paths) -> None:
    result = _sync.sync_ledger(bg_paths)
    assert result.ok
    assert result.merged == 0
    assert "this PC does not sync" in result.reason
    assert not bg_paths.data_dir.exists()  # not even a device id was made


def test_a_refused_sign_in_is_a_failure(
    bg_paths: Paths, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    config = tmp_path / "firebase.json"
    config.write_text("{}", encoding="utf-8")
    monkeypatch.setattr("crdt_sync.CONFIG_FILE", config)

    def refused() -> object:
        msg = "no session"
        raise crdt_sync.FirebaseAuthError(msg)

    monkeypatch.setattr(_sync_auth, "connect", refused)
    result = _sync.sync_ledger(bg_paths)
    assert result == _sync.SyncResult(
        ok=False, merged=0, reason="sync failed: no session"
    )


def test_the_real_client_is_the_signed_in_one(
    bg_paths: Paths, tmp_path: Path, remote: DirStore, monkeypatch: pytest.MonkeyPatch
) -> None:
    config = tmp_path / "firebase.json"
    config.write_text("{}", encoding="utf-8")
    monkeypatch.setattr("crdt_sync.CONFIG_FILE", config)
    monkeypatch.setattr(_sync_auth, "connect", lambda: remote)
    _ledger.append(bg_paths.ledger, bg_paths.key_file, CREDIT_ROW)
    result = _sync.sync_ledger(bg_paths, params=CHEAP)
    assert result.ok
    assert remote.puts


@pytest.mark.parametrize(("ok", "code"), [(True, 0), (False, 1)])
def test_the_sync_command_exits_1_only_on_a_failure(
    bg_paths: Paths,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
    *,
    ok: bool,
    code: int,
) -> None:
    caplog.set_level("INFO")
    seen: list[Paths] = []

    def fake(paths: Paths) -> _sync.SyncResult:
        seen.append(paths)
        return _sync.SyncResult(ok=ok, merged=0, reason="said why")

    monkeypatch.setattr(_sync, "sync_ledger", fake)
    assert _cli.main(["sync"]) == code
    assert seen == [bg_paths]
    assert "said why" in caplog.text


def test_the_sync_command_publishes_what_it_took(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The status file must not wait for the next photo pass."""

    def took(paths: Paths) -> _sync.SyncResult:
        _ledger.append(paths.ledger, paths.key_file, CREDIT_ROW)
        return _sync.SyncResult(ok=True, merged=1, reason="pushed 0 rows, took 1")

    monkeypatch.setattr(_sync, "sync_ledger", took)
    assert _cli.main(["sync"]) == 0
    assert bg_paths.next_file.exists()


def test_the_sync_command_with_nothing_new_publishes_nothing(bg_paths: Paths) -> None:
    assert _cli.main(["sync"]) == 0  # off: this PC has no crdt-sync config
    assert not bg_paths.next_file.exists()
