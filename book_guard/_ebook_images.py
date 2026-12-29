# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The pictures of a PDF, for the in-app reader.

The served text has no pictures, and its offsets carry the page map, the
sessions and the grading: they never change. So the pictures are files of
their own, each with the offset of the paragraph it stands before:

* ``Reading/ebooks/<isbn>/<sha>.jpg`` -- one picture;
* ``Reading/ebooks/<isbn>.images.json`` -- their list, in reading order.

A picture is cut from its rendered page, not taken out of the file: that
keeps its mask, its colours and the labels drawn over it, and puts one that
is stored in strips together again.
"""

from __future__ import annotations

import bisect
from dataclasses import dataclass
import html
import re
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from collections.abc import Iterable

MIN_SIDE: Final = 40
"""Points: a smaller picture is a bullet, an icon or a rule."""
GAP: Final = 6
"""Points between two pictures that are shown as one."""
SCAN_SHARE: Final = 0.85
"""A picture over this much of a page *with text* is the page's own scan."""
SCAN_TEXT: Final = 300
"""Characters that make a page one with text."""

_PAGE: Final = re.compile(
    r'<page number="\d+"[^>]*height="(\d+)" width="(\d+)"[^>]*>(.*?)</page>', re.DOTALL
)
_IMAGE: Final = re.compile(
    r'<image top="(-?\d+)" left="(-?\d+)" width="(\d+)" height="(\d+)"'
)
_TEXT: Final = re.compile(
    r'<text top="(-?\d+)"[^>]*height="(\d+)"[^>]*>(.*?)</text>', re.DOTALL
)
_TAG: Final = re.compile(r"<[^>]+>")


@dataclass(frozen=True)
class Rect:
    """A rectangle on a page, in points from its top left corner."""

    left: int
    top: int
    right: int
    bottom: int

    def near(self, other: Rect) -> bool:
        """Whether the two touch, or nearly."""
        return (
            self.left <= other.right + GAP
            and other.left <= self.right + GAP
            and self.top <= other.bottom + GAP
            and other.top <= self.bottom + GAP
        )

    def join(self, other: Rect) -> Rect:
        """The rectangle around both."""
        return Rect(
            min(self.left, other.left),
            min(self.top, other.top),
            max(self.right, other.right),
            max(self.bottom, other.bottom),
        )


@dataclass(frozen=True)
class Picture:
    """One picture: its page (from 0), its place there and in the text."""

    page: int
    rect: Rect
    at: int
    """The start of the paragraph it stands before (or the text's end)."""


def merged(rects: Iterable[Rect]) -> list[Rect]:
    """``rects`` with those that touch joined, top to bottom."""
    out: list[Rect] = []
    for new in rects:
        rect = new
        while near := [r for r in out if r.near(rect)]:
            for r in near:
                out.remove(r)
                rect = rect.join(r)
        out.append(rect)
    return sorted(out, key=lambda r: (r.top, r.left))


def _squeezed(text: str) -> str:
    return "".join(text.split())


def pictures(xml: str, raw: str, text: str) -> list[Picture]:
    """The pictures of a book, placed in its served ``text``.

    ``xml`` is ``pdftohtml -xml -zoom 1``'s, ``raw`` ``pdftotext``'s with its
    form feeds: ``text`` is ``raw`` with other white space only, so counting
    the other characters finds each page's part of it exactly.
    """
    solid = [i for i, c in enumerate(text) if not c.isspace()]
    starts = [0, *(m.end() for m in re.finditer(r"\n\s*\n\s*", text)), len(text)]
    found: list[Picture] = []
    before = 0
    for number, (page, words) in enumerate(
        zip(_PAGE.finditer(xml), raw.split("\f"), strict=False)
    ):
        height, width, body = int(page[1]), int(page[2]), page[3]
        here = _squeezed(words)
        lines = [
            (int(t[1]) + int(t[2]), _squeezed(html.unescape(_TAG.sub("", t[3]))))
            for t in _TEXT.finditer(body)
        ]
        for rect in _shown(body, width, height, len(here)):
            at = before + _chars_above(rect, lines, here)
            offset = solid[at - 1] + 1 if at else 0
            found.append(
                Picture(number, rect, starts[bisect.bisect_left(starts, offset)])
            )
        before += len(here)
    return found


def _shown(body: str, width: int, height: int, chars: int) -> list[Rect]:
    """The page's pictures worth showing, cut to the page."""
    rects = merged(
        Rect(
            max(0, int(m[2])),
            max(0, int(m[1])),
            min(width, int(m[2]) + int(m[3])),
            min(height, int(m[1]) + int(m[4])),
        )
        for m in _IMAGE.finditer(body)
        if int(m[3]) >= MIN_SIDE and int(m[4]) >= MIN_SIDE
    )
    scan = SCAN_SHARE * width * height
    return [
        r
        for r in rects
        if chars < SCAN_TEXT or (r.right - r.left) * (r.bottom - r.top) < scan
    ]


def _chars_above(rect: Rect, lines: list[tuple[int, str]], page: str) -> int:
    """How many of the ``page``'s characters come before the picture."""
    middle = (rect.top + rect.bottom) / 2
    for _, line in sorted((x for x in lines if x[0] <= middle), reverse=True):
        if line and (at := page.find(line)) >= 0:
            return at + len(line)
    return 0
