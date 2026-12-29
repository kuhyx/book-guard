# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Cutting a PDF's pictures out and serving them to the in-app reader.

Where they are is :mod:`book_guard._ebook_images`'s; this renders the pages,
writes the files and their list. Seconds of work, so only the index run does
it (:func:`serve`); the photo pass asks :func:`pending` and starts that run.
"""

from __future__ import annotations

import hashlib
import io
import json
import logging
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from typing import TYPE_CHECKING, Any, Final

from PIL import Image

from book_guard import _ebook, _ledger
from book_guard._atomic_json import write_json
from book_guard._bookindex import load
from book_guard._books import current
from book_guard._ebook_images import pictures
from book_guard._ebook_text import served_text

if TYPE_CHECKING:
    from book_guard._ebook_images import Picture
    from book_guard._paths import Paths

_logger: Final = logging.getLogger(__name__)

VERSION: Final = 1
"""Raised when the pictures of books already served must be cut again."""
DPI: Final = 150
POINTS: Final = 72
QUALITY: Final = 82
TIMEOUT_S: Final = 300


def _list_file(paths: Paths, isbn: str) -> Path:
    """The app's list of ``isbn``'s pictures."""
    return paths.ebooks / f"{isbn}.images.json"


def _listed(paths: Paths, isbn: str) -> dict[str, Any]:
    """The list as last written; empty when there is none to trust."""
    path = _list_file(paths, isbn)
    if not path.exists():
        return {}
    try:
        found = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        _logger.warning("unreadable %s (%s): cut again", path.name, exc)
        return {}
    return found if isinstance(found, dict) else {}


def _source(paths: Paths) -> tuple[str, Path, str, str] | None:
    """The current book with a page map and a PDF: isbn, PDF, text sha, signature."""
    book = current(_ledger.load(paths.ledger, paths.key_file))
    found = _ebook.load_map(paths, book.isbn) if book else None
    if found is None:
        return None
    pdf = paths.data_dir / "books" / f"{found.isbn}.pdf"
    if not pdf.exists():
        return None
    stat = pdf.stat()
    made_from = f"{VERSION}:{stat.st_size}:{stat.st_mtime_ns}:{found.text_sha}"
    return found.isbn, pdf, found.text_sha, made_from


def pending(paths: Paths) -> bool:
    """Whether the current book's pictures were never cut from this PDF and text.

    A try that failed counts as done here: only the next index run repeats it,
    not every photo pass.
    """
    source = _source(paths)
    return source is not None and _listed(paths, source[0]).get("from") != source[3]


def serve(paths: Paths) -> bool:
    """Cut and serve the current book's pictures; whether a list was written."""
    source = _source(paths)
    if source is None:
        return False
    isbn, pdf, text_sha, made_from = source
    old = _listed(paths, isbn)
    if old.get("from") == made_from and not old.get("failed"):
        return False
    index = load(paths, isbn)
    text = served_text(index.text if index else "")
    entries: list[dict[str, Any]] = []
    failed = ""
    if hashlib.sha256(text.encode()).hexdigest() != text_sha:
        # A new file whose pages are not located yet: the app reads the old one.
        failed = "the page map is of another text"
        _logger.info("%s: no pictures in the app: %s", isbn, failed)
    else:
        try:
            entries = _cut(pdf, _found(pdf, text), paths.ebooks / isbn)
        except (OSError, subprocess.SubprocessError) as exc:
            _logger.warning("%s: no pictures in the app (%s)", isbn, exc)
            failed = str(exc)
    write_json(
        _list_file(paths, isbn),
        {
            "schema": 1,
            "from": made_from,
            "text_sha": text_sha,
            "failed": failed,
            "images": entries,
        },
        indent=1,
    )
    _logger.info("%s: %d pictures for the app", isbn, len(entries))
    return True


def state_info(paths: Paths, isbn: str) -> dict[str, Any] | None:
    """``state.json``'s ``book.ebook``: the text and map, and the pictures' list.

    ``images_sha`` changes with the list, so the app knows to fetch it again.
    """
    info = _ebook.state_info(paths, isbn)
    if info is None:
        return None
    listed = _listed(paths, isbn)
    if not listed.get("images") or listed.get("text_sha") != info["text_sha"]:
        return info
    sha = hashlib.sha256(json.dumps(listed["images"]).encode()).hexdigest()
    return {
        **info,
        "images": f"ebooks/{_list_file(paths, isbn).name}",
        "images_sha": sha,
    }


def _run(*command: str) -> bytes:
    """The output of a poppler tool."""
    return subprocess.run(
        command, check=True, capture_output=True, timeout=TIMEOUT_S
    ).stdout


def _found(pdf: Path, text: str) -> list[Picture]:
    """The pictures of ``pdf``, placed in ``text``."""
    with TemporaryDirectory(prefix="book_guard-") as tmp:
        stem = Path(tmp) / "book"
        _run("pdftohtml", "-xml", "-q", "-zoom", "1", str(pdf), str(stem))
        xml = stem.with_suffix(".xml").read_text(encoding="utf-8", errors="replace")
    raw = _run("pdftotext", "-enc", "UTF-8", str(pdf), "-")
    return pictures(xml, raw.decode("utf-8", errors="replace"), text)


def _cut(pdf: Path, found: list[Picture], folder: Path) -> list[dict[str, Any]]:
    """Write each picture to ``folder``; the list the app reads."""
    entries = []
    page, rendered = -1, None
    for picture in found:
        if picture.page != page or rendered is None:
            page = picture.page
            rendered = _render(pdf, page + 1)
        box = picture.rect
        cut = rendered.crop(
            tuple(
                round(side * DPI / POINTS)
                for side in (box.left, box.top, box.right, box.bottom)
            )
        )
        out = io.BytesIO()
        cut.save(out, "JPEG", quality=QUALITY, optimize=True)
        name = f"{hashlib.sha256(out.getvalue()).hexdigest()[:16]}.jpg"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / name).write_bytes(out.getvalue())
        entries.append(
            {
                "at": picture.at,
                "file": f"ebooks/{folder.name}/{name}",
                "width": cut.width,
                "height": cut.height,
            }
        )
    return entries


def _render(pdf: Path, number: int) -> Image.Image:
    """Page ``number`` (from 1) of ``pdf`` as a picture."""
    only = ("-f", str(number), "-l", str(number), "-singlefile")
    page = _run("pdftoppm", "-r", str(DPI), *only, str(pdf))
    return Image.open(io.BytesIO(page)).convert("RGB")
