# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The upload inbox: settle window, deferrals, duplicates and rejections."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
import json
import os
from typing import TYPE_CHECKING

from PIL import Image
import pytest

from book_guard import _inbox, _photos
from book_guard._books import Chapter
from book_guard._claude import ClaudeUnavailableError
from book_guard._photo import PhotoFile
from book_guard._photo_context import sidecar_path
from book_guard._photos import REJECTED
from book_guard._vision import ISBN, PAGE, Reading
from book_guard.tests._flow_helpers import T0, sha

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

    from book_guard._pagenum import Context
    from book_guard._paths import Paths

UPLOADED = T0 + timedelta(minutes=30)
NOW = UPLOADED.timestamp() + 60


def _drop(
    paths: Paths,
    name: str,
    *,
    mtime: float = UPLOADED.timestamp(),
    page: int | None = None,
) -> Path:
    """An inbox photo; ``page`` is the number its sidecar note carries."""
    paths.inbox.mkdir(parents=True, exist_ok=True)
    path = paths.inbox / name
    path.write_bytes(name.encode())
    os.utime(path, (mtime, mtime))
    if page is not None:
        sidecar_path(path).write_text(json.dumps({"page": page}), encoding="utf-8")
    return path


def _fake_open(
    monkeypatch: pytest.MonkeyPatch, photos: dict[str, PhotoFile | None]
) -> None:
    monkeypatch.setattr(_inbox, "open_photo", lambda path: photos[path.name])


def _photo(name: str, taken: datetime | None = T0) -> PhotoFile:
    return PhotoFile(sha=sha(name), taken_at=taken, jpeg_b64=name)


def _page_reader(page: int = 12) -> Callable[[Path, Context], Reading]:
    return lambda _path, _context: Reading(
        kind=PAGE, page_number=page, isbn=None, text="words"
    )


def test_missing_inbox_reads_nothing(bg_paths: Paths) -> None:
    result = _inbox.process_inbox(bg_paths, now=NOW)
    assert result == _inbox.InboxResult()
    assert _inbox.unsettled(bg_paths.inbox) == 0


def test_reads_a_page_and_files_it_away(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _drop(bg_paths, "a.jpg", page=12)
    _fake_open(monkeypatch, {"a.jpg": _photo("a")})
    result = _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW)
    (record,) = result.read
    assert (record.kind, record.page, record.text) == (PAGE, 12, "words")
    assert record.uploaded_at == UPLOADED.isoformat()
    assert not (bg_paths.inbox / "a.jpg").exists()
    assert (bg_paths.processed / f"{sha('a')[:12]}-a.jpg").exists()
    assert _photos.load(bg_paths.photos)[sha("a")] == record
    assert result.new_isbns == []


def test_skips_unsettled_non_images_dirs_and_vanished(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _drop(bg_paths, "fresh.png", mtime=NOW - 1)
    _drop(bg_paths, "notes.txt")
    (bg_paths.inbox / "sub.jpg").mkdir()
    (bg_paths.inbox / "gone.jpg").symlink_to(bg_paths.inbox / "nowhere.jpg")
    _fake_open(monkeypatch, {})
    result = _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW)
    assert result == _inbox.InboxResult()
    assert _inbox.unsettled(bg_paths.inbox, now=NOW) == 1


def test_file_vanished_between_listing_and_reading(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(
        _inbox, "_candidates", lambda inbox, _now: [inbox / "raced.jpg"]
    )
    assert _inbox.process_inbox(bg_paths, now=NOW) == _inbox.InboxResult()


def test_undecodable_is_deferred_and_left(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _drop(bg_paths, "half.webp")
    _fake_open(monkeypatch, {"half.webp": None})
    result = _inbox.process_inbox(bg_paths, now=NOW)
    assert result.deferred == ["half.webp"]
    assert (bg_paths.inbox / "half.webp").exists()


def test_duplicate_is_filed_without_reading(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _drop(bg_paths, "a.jpg")
    _fake_open(monkeypatch, {"a.jpg": _photo("a")})
    _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW)
    _drop(bg_paths, "again.jpg")
    _fake_open(monkeypatch, {"again.jpg": _photo("a")})

    def no_read(_path: Path, _context: Context) -> Reading:
        raise AssertionError

    result = _inbox.process_inbox(bg_paths, reader=no_read, now=NOW)
    assert (result.duplicates, result.read) == (1, [])
    assert (bg_paths.processed / f"{sha('a')[:12]}-again.jpg").exists()


@pytest.mark.parametrize(
    ("taken", "reason", "taken_at"),
    [
        (None, "no EXIF capture time", ""),
        (
            UPLOADED - timedelta(days=7, minutes=1),
            "uploaded more than 7 days after it was taken",
            (UPLOADED - timedelta(days=7, minutes=1)).isoformat(),
        ),
    ],
)
def test_rejections_are_recorded(
    bg_paths: Paths,
    monkeypatch: pytest.MonkeyPatch,
    taken: datetime | None,
    reason: str,
    taken_at: str,
) -> None:
    _drop(bg_paths, "r.jpg")
    _fake_open(monkeypatch, {"r.jpg": _photo("r", taken)})
    (record,) = _inbox.process_inbox(bg_paths, now=NOW).read
    assert (record.status, record.reason, record.kind) == (REJECTED, reason, "other")
    assert record.taken_at == taken_at


@pytest.mark.parametrize(
    ("noted", "clock"),
    [(T0, T0), (UPLOADED + timedelta(hours=2), UPLOADED)],
)
def test_the_phones_time_stands_in_for_a_missing_exif_time(
    bg_paths: Paths,
    monkeypatch: pytest.MonkeyPatch,
    noted: datetime,
    clock: datetime,
) -> None:
    """A camera that writes no time loses no session; never after the upload."""
    path = _drop(bg_paths, "t.jpg")
    note = {"page": 12, "taken_at": noted.isoformat()}
    sidecar_path(path).write_text(json.dumps(note), encoding="utf-8")
    _fake_open(monkeypatch, {"t.jpg": _photo("t", None)})
    (record,) = _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW).read
    assert (record.status, record.page) == ("ok", 12)
    assert record.taken_at == clock.isoformat()


def test_the_photos_own_time_wins_over_the_phones(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    path = _drop(bg_paths, "o.jpg")
    note = {"page": 12, "taken_at": UPLOADED.isoformat()}
    sidecar_path(path).write_text(json.dumps(note), encoding="utf-8")
    _fake_open(monkeypatch, {"o.jpg": _photo("o")})
    (record,) = _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW).read
    assert record.taken_at == T0.isoformat()


def test_a_week_old_photo_still_counts(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The phone queues offline: six days in the outbox is not a rejection."""
    _drop(bg_paths, "late.jpg", page=12)
    _fake_open(monkeypatch, {"late.jpg": _photo("late", UPLOADED - timedelta(days=6))})
    (record,) = _inbox.process_inbox(bg_paths, reader=_page_reader(), now=NOW).read
    assert record.status != REJECTED


def test_claude_down_stops_the_pass(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Only contents photos need Claude; an outage leaves them in the inbox."""
    _drop(bg_paths, "toc-1.jpg", mtime=UPLOADED.timestamp() - 2)
    _drop(bg_paths, "toc-2.jpg")
    _fake_open(monkeypatch, {"toc-1.jpg": _photo("1"), "toc-2.jpg": _photo("2")})
    calls: list[str] = []

    def down(_path: Path, b64: str) -> tuple[Chapter, ...]:
        calls.append(b64)
        msg = "offline"
        raise ClaudeUnavailableError(msg)

    result = _inbox.process_inbox(bg_paths, toc_reader=down, now=NOW)
    assert result.deferred == ["toc-1.jpg"]
    assert calls == ["1"]
    assert (bg_paths.inbox / "toc-1.jpg").exists()
    assert (bg_paths.inbox / "toc-2.jpg").exists()
    assert not bg_paths.photos.exists()


def test_isbn_collection(bg_paths: Paths, monkeypatch: pytest.MonkeyPatch) -> None:
    _drop(bg_paths, "a.jpg", mtime=UPLOADED.timestamp() - 2)
    _drop(bg_paths, "b.jpg")
    _fake_open(monkeypatch, {"a.jpg": _photo("a"), "b.jpg": _photo("b")})
    barcodes = {"a": "9780140449136", "b": None}
    result = _inbox.process_inbox(
        bg_paths, barcode=lambda path: barcodes[path.stem], now=NOW
    )
    assert result.new_isbns == ["9780140449136"]
    assert [r.kind for r in result.read] == [ISBN, "other"]


def test_real_jpeg_with_exif_default_clock(bg_paths: Paths) -> None:
    """End to end through the real decoder; ``now`` from the real clock."""
    bg_paths.inbox.mkdir(parents=True)
    taken = datetime.now(tz=UTC) - timedelta(minutes=10)
    image = Image.new("RGB", (32, 32), "white")
    exif = image.getexif()
    exif[0x0132] = taken.astimezone().strftime("%Y:%m:%d %H:%M:%S")
    path = bg_paths.inbox / "real.jpg"
    image.save(path, exif=exif)
    sidecar_path(path).write_text('{"page": 7}', encoding="utf-8")
    old = datetime.now(tz=UTC).timestamp() - 60
    os.utime(path, (old, old))
    (record,) = _inbox.process_inbox(bg_paths, reader=_page_reader(7)).read
    assert record.page == 7
    assert record.taken_at.startswith(taken.astimezone().strftime("%Y-%m-%dT%H:%M"))
    (bg_paths.inbox / "uploading.jpg").write_bytes(b"x")
    assert _inbox.unsettled(bg_paths.inbox) == 1  # real clock, just written


def test_contents_photo_is_read_as_chapters(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _drop(bg_paths, "toc-a.jpg")
    _drop(bg_paths, "toc-b.jpg", mtime=UPLOADED.timestamp() + 1)
    _fake_open(
        monkeypatch,
        {"toc-a.jpg": _photo("toc-a", taken=None), "toc-b.jpg": _photo("toc-b")},
    )
    found = {
        "toc-a": (Chapter(1, "One"), Chapter(30, "Two")),
        "toc-b": (),
    }
    result = _inbox.process_inbox(
        bg_paths, toc_reader=lambda _path, b64: found[b64], now=NOW
    )
    first, second = result.read
    assert (first.kind, first.taken_at, first.text) == ("toc", "", "1\tOne\n30\tTwo")
    assert second.taken_at == T0.isoformat()
    assert result.contents == [found["toc-a"]]
