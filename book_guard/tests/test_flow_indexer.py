# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The background index run: queueing, the unit kick, the lock, the CLI."""

from __future__ import annotations

import subprocess
import sys
from typing import TYPE_CHECKING

import pytest

from book_guard import _cli, _index_cli, _indexer, _indexjob, _sync
from book_guard._flock import being_written
from book_guard.tests._flow_helpers import LONG_TEXT, add_book
from book_guard.tests._index_helpers import drop

if TYPE_CHECKING:
    from pathlib import Path

    from book_guard._paths import Paths

Out = pytest.CaptureFixture[str]


# -- _indexer -----------------------------------------------------------------


def test_lock_is_exclusive(bg_paths: Paths) -> None:
    with _indexer.index_lock(bg_paths) as first:
        assert first
        with _indexer.index_lock(bg_paths) as second:
            assert not second
        assert _indexer.run_index(bg_paths) is None


def test_queued_and_mark_queued(bg_paths: Paths) -> None:
    assert _indexer.queued(bg_paths) == []
    assert not _indexer.mark_queued(bg_paths)
    drop(bg_paths, "b.txt")
    drop(bg_paths, "a.PDF")
    drop(bg_paths, "notes.doc")
    (bg_paths.books / "dir.txt").mkdir()
    assert [p.name for p in _indexer.queued(bg_paths)] == ["a.PDF", "b.txt"]
    assert _indexer.mark_queued(bg_paths)
    job = _indexjob.load(bg_paths) or {}
    assert (job["file"], job["stage"]) == ("a.PDF", "uploaded")
    stamp = job["updated_at"]
    assert _indexer.mark_queued(bg_paths)  # same file, same stage: untouched
    assert (_indexjob.load(bg_paths) or {})["updated_at"] == stamp


def test_mark_queued_leaves_a_running_job_and_a_held_lock(bg_paths: Paths) -> None:
    drop(bg_paths)
    _indexjob.write(bg_paths, "other.txt", "embedding")
    assert _indexer.mark_queued(bg_paths)
    assert (_indexjob.load(bg_paths) or {})["file"] == "other.txt"
    _indexjob.write(bg_paths, "other.txt", "done")
    with _indexer.index_lock(bg_paths):
        assert _indexer.mark_queued(bg_paths)
    assert (_indexjob.load(bg_paths) or {})["stage"] == "done"


def test_kick_in_the_sandbox_does_nothing(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    monkeypatch.setenv("BOOK_GUARD_ROOT", str(tmp_path))
    _indexer.kick(
        _indexer.INDEX_UNIT
    )  # conftest's systemctl stub would raise if it ran


def test_kick_without_systemctl(caplog: pytest.LogCaptureFixture) -> None:
    _indexer.kick(_indexer.INDEX_UNIT)
    assert "no systemctl" in caplog.text


@pytest.mark.parametrize(("code", "logged"), [(0, False), (1, True)])
def test_kick_starts_the_unit_without_waiting(
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
    *,
    code: int,
    logged: bool,
) -> None:
    calls: list[list[str]] = []

    def run(cmd: list[str], **_kw: object) -> subprocess.CompletedProcess[str]:
        calls.append(cmd)
        return subprocess.CompletedProcess(cmd, code, "", "unit not found")

    monkeypatch.setattr("book_guard._indexer.shutil.which", lambda _n: "/bin/sc")
    monkeypatch.setattr("book_guard._indexer.subprocess.run", run)
    _indexer.kick(_indexer.INDEX_UNIT)
    assert calls == [["/bin/sc", "--user", "start", "--no-block", _indexer.INDEX_UNIT]]
    assert ("could not start" in caplog.text) is logged


def test_kick_survives_a_service_manager_that_does_not_answer(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    def run(cmd: list[str], *, timeout: float, **_kw: object) -> None:
        raise subprocess.TimeoutExpired(cmd, timeout)

    monkeypatch.setattr("book_guard._indexer.shutil.which", lambda _n: "/bin/sc")
    monkeypatch.setattr("book_guard._indexer.subprocess.run", run)
    _indexer.kick(_indexer.INDEX_UNIT)  # the pass goes on
    assert "systemd gave no answer" in caplog.text


def test_run_index_drains_files_dropped_mid_run(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    batches = iter([["one"], ["two"], []])
    monkeypatch.setattr(_indexer, "attach_dropped", lambda _p: next(batches))
    assert _indexer.run_index(bg_paths) == ["one", "two"]


def test_being_written_is_about_an_open_writer(
    bg_paths: Paths, caplog: pytest.LogCaptureFixture
) -> None:
    path = drop(bg_paths)
    with path.open("a", encoding="utf-8"):
        assert being_written(path)
    with path.open(encoding="utf-8"):
        assert not being_written(path)  # a reader is no upload
    path.unlink()
    assert not being_written(path)
    assert "cannot tell if war.txt is still uploading" in caplog.text


def test_run_index_waits_for_an_upload_to_end(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    # 2026-12-29: a 15 MB PDF took 8 s to upload, the unit started on its
    # first byte and called the half file broken ("Couldn't read xref table").
    caplog.set_level("INFO")
    add_book(bg_paths)
    half = len(LONG_TEXT) // 2
    path = drop(bg_paths, text=LONG_TEXT[:half])
    slept: list[float] = []
    with path.open("a", encoding="utf-8") as upload:

        def more_arrives(seconds: float) -> None:
            slept.append(seconds)
            if len(slept) == 2:
                upload.write(LONG_TEXT[half:])
                upload.close()

        monkeypatch.setattr("book_guard._indexer.time.sleep", more_arrives)
        messages = _indexer.run_index(bg_paths) or []
    assert [m.split(":")[0] for m in messages] == ["Attached war.txt"]
    assert len(slept) == 2
    assert caplog.text.count("a book file is still uploading") == 1
    done = bg_paths.books / "done" / "war.txt"
    assert done.read_text(encoding="utf-8") == LONG_TEXT


def test_run_index_leaves_an_endless_upload_queued(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    add_book(bg_paths)
    path = drop(bg_paths)
    slept: list[float] = []
    monkeypatch.setattr("book_guard._indexer.time.sleep", slept.append)
    with path.open("a", encoding="utf-8"):
        assert _indexer.run_index(bg_paths) == []
    assert sum(slept) == _indexer._UPLOAD_WAIT_MAX
    assert path.exists()  # not failed: the end of the upload starts the unit
    assert not (bg_paths.books / "failed").exists()


def test_process_marks_and_kicks_but_never_indexes(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    add_book(bg_paths)
    drop(bg_paths)
    kicked: list[str] = []
    monkeypatch.setattr("book_guard._actions.kick", kicked.append)
    _cli.main(["process"])
    # The index unit for the dropped file; the ledger sync starts on each pass.
    assert kicked == [_indexer.INDEX_UNIT, _sync.SYNC_UNIT]
    assert (bg_paths.books / "war.txt").exists()  # photos first: not indexed
    assert (_indexjob.load(bg_paths) or {})["stage"] == "uploaded"


# -- CLI ----------------------------------------------------------------------


def test_cli_index(bg_paths: Paths, capsys: Out) -> None:
    add_book(bg_paths)
    drop(bg_paths)
    assert _cli.main(["index"]) == 0
    assert capsys.readouterr().out.startswith("Attached war.txt:")
    with _indexer.index_lock(bg_paths):
        assert _cli.main(["index"]) == 0
        assert "another index run is going" in capsys.readouterr().out


def test_cli_index_with_nothing_dropped_sends_no_toast(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    sent: list[str] = []
    monkeypatch.setattr(_index_cli, "notify", lambda body, **_k: sent.append(body))
    assert _cli.main(["index"]) == 0
    assert sent == []
    add_book(bg_paths)
    drop(bg_paths)
    assert _cli.main(["index"]) == 0
    assert sent == ["📖 ✓"]


def test_cli_attach_waits_for_an_index_run(
    bg_paths: Paths, tmp_path: Path, capsys: Out
) -> None:
    add_book(bg_paths)
    book = tmp_path / "war.txt"
    book.write_text(LONG_TEXT, encoding="utf-8")
    with _indexer.index_lock(bg_paths):
        assert _cli.main(["attach", str(book)]) == 1
    assert "an index run is going" in capsys.readouterr().out


def test_cli_index_without_fastembed_says_why_and_keeps_the_book(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, capsys: Out
) -> None:
    add_book(bg_paths)
    drop(bg_paths)
    monkeypatch.setitem(sys.modules, "fastembed", None)
    assert _cli.main(["index"]) == 1
    err = capsys.readouterr().err
    assert err.strip() == "fastembed needs Python <3.15 (no onnxruntime wheel yet)"
    # Not failed, not done: the next run (on a Python with fastembed) resumes it.
    assert (bg_paths.books / "war.txt").exists()
