# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The app's ``type_page`` request: a page number typed for a photo with none."""

from __future__ import annotations

from dataclasses import replace
from datetime import timedelta
import json
import os
from typing import TYPE_CHECKING

import pytest

from book_guard import _inbox, _photos, _quiz, _reread
from book_guard._app_handlers import HANDLERS
from book_guard._photo import PhotoFile
from book_guard._photos import OK, REJECTED
from book_guard._quiz import Verdict
from book_guard._requests import Response, handle_requests
from book_guard._vision import OTHER, PAGE, Reading
from book_guard.tests._flow_helpers import (
    T0,
    make_book,
    only_session,
    quiz_pair,
    rec,
    seed_photos,
    sha,
)

if TYPE_CHECKING:
    from collections.abc import Callable
    from datetime import datetime
    from pathlib import Path

    from book_guard._pagenum import Context
    from book_guard._paths import Paths


def _chapter_opener(paths: Paths, *, kind: str = OTHER, status: str = REJECTED) -> str:
    record = rec("start_a", None, T0, kind=kind, status=status)
    seed_photos(paths, record)
    paths.processed.mkdir(parents=True, exist_ok=True)
    (paths.processed / f"{record.sha[:12]}-{record.name}").write_bytes(b"jpeg")
    return record.name


def _reader(
    hints: list[int | None], text: str = "words"
) -> Callable[[Path, Context], Reading]:
    def read(_path: Path, context: Context) -> Reading:
        hints.append(context.hint)
        return Reading(PAGE, context.hint, None, text)

    return read


@pytest.mark.parametrize(
    "request_body",
    [
        {},
        {"photo": "start_a.jpg"},
        {"page": 1},
        {"photo": 5, "page": 1},
        {"photo": "start_a.jpg", "page": True},
        {"photo": "start_a.jpg", "page": "1"},
        {"photo": "start_a.jpg", "page": 0},
        {"photo": "start_a.jpg", "page": -3},
        {"photo": "start_a.jpg", "page": 10000},
    ],
)
def test_bad_requests(bg_paths: Paths, request_body: dict[str, object]) -> None:
    response = _reread.type_page(bg_paths, request_body)
    assert response == Response(ok=False, code="bad_page")


def test_unknown_photo_or_no_capture_time(bg_paths: Paths) -> None:
    name = _chapter_opener(bg_paths)
    assert _reread.type_page(bg_paths, {"photo": "nope.jpg", "page": 1}) == Response(
        ok=False, code="no_photo"
    )
    (record,) = _photos.load(bg_paths.photos).values()
    seed_photos(bg_paths, replace(record, taken_at=""))
    assert _reread.type_page(bg_paths, {"photo": name, "page": 1}).code == "no_photo"


def test_a_time_that_can_be_read_now_saves_a_refused_photo(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Refused for its EXIF time once (2026-12-25): the number typed counts."""
    name = _chapter_opener(bg_paths)
    (record,) = _photos.load(bg_paths.photos).values()
    seed_photos(bg_paths, replace(record, taken_at="", uploaded_at=T0.isoformat()))
    opened = PhotoFile(sha=record.sha, taken_at=T0, jpeg_b64="x")
    monkeypatch.setattr(_reread, "open_photo", lambda _path: opened)
    monkeypatch.setattr(_reread, "read", _reader([]))
    assert _reread.type_page(bg_paths, {"photo": name, "page": 31}).ok
    (record,) = _photos.load(bg_paths.photos).values()
    assert (record.page, record.status, record.taken) == (31, OK, T0)


@pytest.mark.parametrize(
    ("noted", "clock"),
    [
        ((T0 - timedelta(minutes=4)).isoformat(), T0 - timedelta(minutes=4)),
        ((T0 + timedelta(minutes=4)).isoformat(), T0),
        ("noon", None),
    ],
)
def test_the_phones_time_saves_a_refused_photo_with_none(
    bg_paths: Paths,
    monkeypatch: pytest.MonkeyPatch,
    noted: str,
    clock: datetime | None,
) -> None:
    """The app sends a refused session photo's number and time again."""
    name = _chapter_opener(bg_paths)
    (record,) = _photos.load(bg_paths.photos).values()
    seed_photos(bg_paths, replace(record, taken_at="", uploaded_at=T0.isoformat()))
    monkeypatch.setattr(_reread, "read", _reader([]))
    request = {"photo": name, "page": 31, "taken_at": noted}
    assert _reread.type_page(bg_paths, request).ok == (clock is not None)
    (record,) = _photos.load(bg_paths.photos).values()
    assert record.taken_at == (clock.isoformat() if clock else "")


def test_a_read_number_is_never_overridden(bg_paths: Paths) -> None:
    seed_photos(bg_paths, rec("start_b", 51, T0))
    response = _reread.type_page(bg_paths, {"photo": "start_b.jpg", "page": 3})
    assert response == Response(ok=False, code="already_read", data={"page": 51})
    (record,) = _photos.load(bg_paths.photos).values()
    assert (record.page, record.page_source) == (51, "")


@pytest.mark.parametrize("kind", ["isbn", "toc", "ebook"])
def test_only_page_or_other_photos(bg_paths: Paths, kind: str) -> None:
    name = _chapter_opener(bg_paths, kind=kind, status=OK)
    assert _reread.type_page(bg_paths, {"photo": name, "page": 1}).code == "refused"


def test_filed_photo_gone(bg_paths: Paths) -> None:
    name = _chapter_opener(bg_paths)
    for path in bg_paths.processed.iterdir():
        path.unlink()
    response = _reread.type_page(bg_paths, {"photo": name, "page": 1})
    assert response == Response(ok=False, code="photo_gone")


def test_typed_page_is_trusted_and_recorded_as_typed(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    name = _chapter_opener(bg_paths)
    hints: list[int | None] = []
    monkeypatch.setattr(_reread, "read", _reader(hints))
    response = _reread.type_page(bg_paths, {"photo": name, "page": 1})
    assert response == Response(ok=True, code="read", data={"page": 1})
    assert hints == [1]  # the phone's channel: the page is the reader's hint
    (record,) = _photos.load(bg_paths.photos).values()
    assert (record.kind, record.page, record.status, record.reason) == (PAGE, 1, OK, "")
    assert (record.page_source, record.text) == ("typed", "words")


def test_typed_page_keeps_the_old_text_when_nothing_is_transcribed(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    name = _chapter_opener(bg_paths)
    (record,) = _photos.load(bg_paths.photos).values()
    seed_photos(bg_paths, replace(record, text="old"))
    monkeypatch.setattr(_reread, "read", _reader([], text=""))
    assert _reread.type_page(bg_paths, {"photo": name, "page": 1}).ok
    (record,) = _photos.load(bg_paths.photos).values()
    assert record.text == "old"


def test_the_handler_is_registered_and_answers_over_the_request_channel(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    assert HANDLERS["type_page"] is _reread.type_page
    name = _chapter_opener(bg_paths)
    monkeypatch.setattr(_reread, "read", _reader([]))
    bg_paths.requests.mkdir(parents=True, exist_ok=True)
    body = {"id": "req-type-1", "type": "type_page", "photo": name, "page": 1}
    (bg_paths.requests / "req-type-1.json").write_text(json.dumps(body))
    assert handle_requests(bg_paths, HANDLERS) == 1
    reply = json.loads((bg_paths.responses / "req-type-1.json").read_text())
    assert (reply["ok"], reply["code"]) == (True, "read")


def _ask_before_the_pass(paths: Paths, name: str) -> Path:
    """A type_page request for ``name`` while its photo sits in the inbox."""
    paths.requests.mkdir(parents=True, exist_ok=True)
    body = {"id": "req-type-2", "type": "type_page", "photo": name, "page": 29}
    (paths.requests / "req-type-2.json").write_text(json.dumps(body))
    return paths.responses / "req-type-2.json"


def test_a_request_for_a_photo_still_in_the_inbox_waits_for_it(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    # The phone queued the page number while the photo was not read yet (the
    # PC was off, or the upload was still settling): neither is lost.
    bg_paths.inbox.mkdir(parents=True, exist_ok=True)
    name = "stop_a.jpg"
    path = bg_paths.inbox / name
    path.write_bytes(b"jpeg")
    os.utime(path, (T0.timestamp(), T0.timestamp()))
    reply = _ask_before_the_pass(bg_paths, name)
    assert handle_requests(bg_paths, HANDLERS) == 0
    assert not reply.exists()
    assert (bg_paths.requests / "req-type-2.json").exists()  # kept, not refused
    photo = PhotoFile(sha=sha(name), taken_at=T0, jpeg_b64=name)
    monkeypatch.setattr(_inbox, "open_photo", lambda _p: photo)
    monkeypatch.setattr(_inbox, "make_thumb", lambda *_a: None)

    _inbox.process_inbox(bg_paths, barcode=lambda _p: None, now=T0.timestamp() + 60)
    monkeypatch.setattr(_reread, "read", _reader([]))
    assert handle_requests(bg_paths, HANDLERS) == 1
    assert json.loads(reply.read_text())["code"] == "read"
    (record,) = _photos.load(bg_paths.photos).values()
    assert (record.page, record.status, record.page_source) == (29, OK, "typed")


def test_old_caches_load_with_no_source(bg_paths: Paths) -> None:
    record = rec("start_a", 3, T0)
    seed_photos(bg_paths, record)
    raw = json.loads(bg_paths.photos.read_text())
    del raw[record.sha]["page_source"]
    bg_paths.photos.write_text(json.dumps(raw))
    assert _photos.load(bg_paths.photos)[record.sha].page_source == ""


def test_a_credit_using_a_typed_page_says_so(bg_paths: Paths) -> None:
    start, end, check = quiz_pair()
    session = only_session([replace(start, page_source="typed"), end, check])
    entry = _quiz.record_verdict(
        bg_paths, make_book(), session, Verdict(True, "f"), "s"
    )
    assert entry is not None
    assert entry.detail["page_source"] == "typed"
    assert entry.detail["typed_photos"] == "start"


def test_a_credit_from_read_pages_has_no_page_source(bg_paths: Paths) -> None:
    session = only_session(quiz_pair())
    entry = _quiz.record_verdict(
        bg_paths, make_book(), session, Verdict(True, "f"), "s"
    )
    assert entry is not None
    assert "page_source" not in entry.detail
    assert "typed_photos" not in entry.detail


def test_a_changed_prefill_is_filed_as_an_ocr_correction(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    # The keypad was pre-filled with 234 (the phone's reader), the owner sent
    # 237: the photo becomes a page_truth row, as a review-screen fix does.
    name = _chapter_opener(bg_paths)
    monkeypatch.setattr(_reread, "read", _reader([]))
    body = {"photo": name, "page": 237, "ocr_page": 234}
    assert _reread.type_page(bg_paths, body).ok
    rows = json.loads((bg_paths.page_truth_dir / "manifest.json").read_text())
    assert [(r["page"], r["ocr_page"]) for r in rows] == [(237, 234)]
    assert "ocr corrected" in bg_paths.error_log.read_text()


@pytest.mark.parametrize("ocr_page", [None, 237, "234", True])
def test_a_kept_or_missing_prefill_files_nothing(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, ocr_page: object
) -> None:
    name = _chapter_opener(bg_paths)
    monkeypatch.setattr(_reread, "read", _reader([]))
    body = {"photo": name, "page": 237, "ocr_page": ocr_page}
    assert _reread.type_page(bg_paths, body).ok
    assert not (bg_paths.page_truth_dir / "manifest.json").exists()
