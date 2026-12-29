# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A PDF's pictures, cut in the index run and offered to the in-app reader."""

from __future__ import annotations

import io
import json
import logging
from pathlib import Path
import subprocess
from typing import TYPE_CHECKING, Any

from PIL import Image
import pytest

from book_guard import _actions, _ebook, _ebook_pictures, _embed
from book_guard._actions import process
from book_guard._cli import main
from book_guard._ebook_text import served_text
from book_guard._indexer import INDEX_UNIT
from book_guard.tests._ebook_flow import map_book
from book_guard.tests._ebook_helpers import TEXT
from book_guard.tests._flow_helpers import ISBN13, add_book
from book_guard.tests.test_core_ebook_images import image, line, page

if TYPE_CHECKING:
    from book_guard._paths import Paths

XML = page(line(100, "Title"), image(60, 120, 120, 96), image(60, 300, 120, 96)) + page(
    image(0, 0, 240, 120)
)
"""Two pictures on the page the text is on, one on a page of its own."""


class Poppler:
    """Stands in for the poppler tools; every page is half red, half blue."""

    def __init__(self) -> None:
        self.ran: list[str] = []
        self.broken = False

    def __call__(
        self, command: tuple[str, ...], **_k: object
    ) -> subprocess.CompletedProcess[bytes]:
        self.ran.append(command[0])
        if self.broken:
            raise subprocess.CalledProcessError(1, command)
        out = b""
        if command[0] == "pdftohtml":
            Path(command[-1]).with_suffix(".xml").write_text(XML, encoding="utf-8")
        elif command[0] == "pdftotext":
            out = f"{TEXT}\f\f".encode()
        else:
            shown = Image.new("RGB", (1250, 1667), "red")
            shown.paste("blue", (0, 500, 1250, 1667))
            buffer = io.BytesIO()
            shown.save(buffer, "PPM")
            out = buffer.getvalue()
        return subprocess.CompletedProcess(command, 0, out, b"")


@pytest.fixture
def poppler(monkeypatch: pytest.MonkeyPatch) -> Poppler:
    fake = Poppler()
    monkeypatch.setattr(subprocess, "run", fake)
    return fake


@pytest.fixture
def pdf_book(bg_paths: Paths) -> Paths:
    """A mapped book whose file is a PDF."""
    map_book(bg_paths)
    pdf = bg_paths.data_dir / "books" / f"{ISBN13}.pdf"
    pdf.write_bytes(b"%PDF-1.7")
    return bg_paths


def listed(paths: Paths) -> dict[str, Any]:
    return json.loads((paths.ebooks / f"{ISBN13}.images.json").read_text("utf-8"))


def test_the_pictures_are_cut_once_and_offered(
    pdf_book: Paths, poppler: Poppler
) -> None:
    assert _ebook_pictures.pending(pdf_book)
    before = _ebook_pictures.state_info(pdf_book, ISBN13)
    assert before == _ebook.state_info(pdf_book, ISBN13)
    assert before is not None
    assert _ebook_pictures.serve(pdf_book)
    # A page is rendered once, however many pictures it has.
    assert poppler.ran == ["pdftohtml", "pdftotext", "pdftoppm", "pdftoppm"]
    images = listed(pdf_book)["images"]
    text = served_text(TEXT)
    assert [i["at"] for i in images] == [
        text.index("Author"),
        text.index("Author"),
        len(text),
    ]
    assert [(i["width"], i["height"]) for i in images] == [
        (250, 200),
        (250, 200),
        (500, 250),
    ]
    colours = []
    for entry in images[:2]:
        with Image.open(pdf_book.reading_dir / entry["file"]) as cut:
            assert cut.format == "JPEG"
            assert cut.size == (entry["width"], entry["height"])
            colours.append(
                max("RGB", key=lambda c, p=cut: p.getchannel(c).getextrema())
            )
    assert colours == ["R", "B"]
    info = _ebook_pictures.state_info(pdf_book, ISBN13)
    assert info is not None
    assert info == {
        **before,
        "images": f"ebooks/{ISBN13}.images.json",
        "images_sha": info["images_sha"],
    }
    assert not _ebook_pictures.pending(pdf_book)
    assert not _ebook_pictures.serve(pdf_book)
    assert len(poppler.ran) == 4


def test_a_failed_cut_waits_for_the_next_index_run(
    pdf_book: Paths, poppler: Poppler, caplog: pytest.LogCaptureFixture
) -> None:
    poppler.broken = True
    assert _ebook_pictures.serve(pdf_book)
    assert "no pictures in the app" in caplog.text
    assert listed(pdf_book)["failed"]
    assert not _ebook_pictures.pending(pdf_book)  # no photo pass asks again
    info = _ebook_pictures.state_info(pdf_book, ISBN13)
    assert info is not None
    assert "images" not in info
    poppler.broken = False
    assert _ebook_pictures.serve(pdf_book)
    assert len(listed(pdf_book)["images"]) == 3


def test_an_unreadable_list_is_cut_again(
    pdf_book: Paths, poppler: Poppler, caplog: pytest.LogCaptureFixture
) -> None:
    path = pdf_book.ebooks / f"{ISBN13}.images.json"
    path.write_text("{", encoding="utf-8")
    assert _ebook_pictures.pending(pdf_book)
    assert "cut again" in caplog.text
    path.write_text("[]", encoding="utf-8")
    assert _ebook_pictures.serve(pdf_book)
    assert poppler.ran
    assert len(listed(pdf_book)["images"]) == 3


def test_a_new_file_not_located_yet_gives_no_pictures(
    pdf_book: Paths, poppler: Poppler, caplog: pytest.LogCaptureFixture
) -> None:
    _embed.build(pdf_book, ISBN13, "Another book. " * 400, source="book.pdf")
    with caplog.at_level(logging.INFO):
        assert _ebook_pictures.serve(pdf_book)
    assert "of another text" in caplog.text
    assert poppler.ran == []
    assert not _ebook_pictures.pending(pdf_book)


def test_only_a_mapped_pdf_has_pictures(bg_paths: Paths, poppler: Poppler) -> None:
    assert not _ebook_pictures.pending(bg_paths)  # no book
    add_book(bg_paths, pages=120)
    assert not _ebook_pictures.serve(bg_paths)  # no map
    assert _ebook_pictures.state_info(bg_paths, ISBN13) is None
    map_book(bg_paths)
    assert not _ebook_pictures.serve(bg_paths)  # an epub
    assert poppler.ran == []


def test_the_photo_pass_leaves_the_cutting_to_the_index_run(
    pdf_book: Paths,
    poppler: Poppler,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    def offered() -> dict[str, Any]:
        return json.loads(pdf_book.state_file.read_text("utf-8"))["book"]["ebook"]

    kicked: list[str] = []
    monkeypatch.setattr(_actions, "kick", kicked.append)
    process(pdf_book, settle_wait=False)
    assert INDEX_UNIT in kicked
    assert "pdftohtml" not in poppler.ran
    assert "images" not in offered()
    assert main(["index"]) == 0
    assert "pictures ready" in capsys.readouterr().out
    assert offered()["images"] == f"ebooks/{ISBN13}.images.json"
    kicked.clear()
    process(pdf_book, settle_wait=False)
    assert INDEX_UNIT not in kicked
