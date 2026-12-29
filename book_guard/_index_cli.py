# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``book-guard index``: embed the book files the app uploaded."""

from __future__ import annotations

import logging
import sys
from typing import TYPE_CHECKING, Final

from book_guard import _ebook, _ebook_pictures
from book_guard._actions import notify
from book_guard._embed import EmbedderUnavailableError
from book_guard._indexer import run_index
from book_guard._paths import paths
from book_guard._pictos import BOOK, GLYPH, OK
from book_guard._publish import write_next_file
from book_guard._state import snapshot

if TYPE_CHECKING:
    import argparse

_logger: Final = logging.getLogger(__name__)


def _out(text: str) -> None:
    sys.stdout.write(text + "\n")


def cmd_index(_args: argparse.Namespace) -> int:
    """Index book files dropped into ``Reading/books`` (``book-guard index``)."""
    try:
        messages = run_index(paths())
    except EmbedderUnavailableError as exc:
        # The book stays queued and its checkpoint kept: a run on a Python
        # with fastembed resumes it.
        _logger.warning("index failed: %s", exc)
        sys.stderr.write(f"{exc}\n")
        return 1
    if messages is None:
        _out("another index run is going; it picks up new files too")
        return 0
    for message in messages:
        _out(message)
    # Also with no new file: the photo pass starts this run for pages that
    # must be matched by meaning (an ebook in another language).
    if _ebook.refresh(paths()):
        write_next_file(paths(), snapshot(paths()))
        _out("in-app reader: page map ready")
    # After the map is out: cutting a PDF's pictures takes a while.
    if _ebook_pictures.serve(paths()):
        write_next_file(paths(), snapshot(paths()))
        _out("in-app reader: pictures ready")
    if messages:
        notify(f"{GLYPH[BOOK]} {GLYPH[OK]}", icon="emblem-ok")
    return 0
