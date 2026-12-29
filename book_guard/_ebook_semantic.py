# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The page map's knots when the ebook is in another language than the copy.

``_ebook_locate`` matches word stems, so a Polish page never locates in an
English file. Here a page is matched by meaning, with the multilingual
vectors the book file is indexed with anyway. One such match is weak (z 2-6,
where stems give 11-19), so no single one is trusted: the pages must agree.
Measured 2026-12-29 on two books: photos of the same book (Polish pages,
English file) lie within 1.6 pages RMS of a line, another book's 30-86.
"""

from __future__ import annotations

import logging
import math
from textwrap import wrap
from typing import TYPE_CHECKING, Final

import numpy as np

from book_guard._bookindex import unit
from book_guard._ebook_locate import STEP, WINDOW, Knot, knots_from
from book_guard._ebook_map import fit, loo_residuals
from book_guard._embed import EmbedderUnavailableError, embed_queries

if TYPE_CHECKING:
    from collections.abc import Sequence

    from book_guard._bookindex import BookIndex, Matrix
    from book_guard._paths import Paths

_logger: Final = logging.getLogger(__name__)

PIECE: Final = 350
"""Characters embedded at once: the model reads no more than ~128 tokens."""
MIN_PIECE: Final = 80
"""A shorter last piece says too little to be matched."""
MIN_PAGES: Final = 4
"""Fewer pages can agree by chance."""
MIN_AGREEING: Final = 0.75
"""The share of the photographed pages that must lie near the knots' line."""
MAX_OFF_PAGES: Final = 5.0
"""How far (RMS) the pages may lie from where the others put them."""
MAX_STRETCH: Final = 2.0
"""How far the characters a page may be from the whole text's average: pages
photographed close together lie near *some* line in any book, a steep one."""


def _pieces(text: str) -> list[str]:
    """``text`` cut at spaces into pieces of up to :data:`PIECE` characters."""
    pieces = wrap(text, PIECE)
    return pieces[:-1] if pieces[1:] and len(pieces[-1]) < MIN_PIECE else pieces


def _place(vectors: Matrix, index: BookIndex) -> tuple[float, float]:
    """The ``(offset, z)`` of the window that a page's pieces fit best."""
    scores = vectors @ index.vectors.T
    # A passage that is a little like everything must not win every page.
    scores = scores - scores.mean(axis=1, keepdims=True)
    middles = np.asarray([(a + b) / 2 for a, b in index.offsets])
    starts = np.arange(0, max(1, len(index.text) - WINDOW + 1), STEP)
    fits = np.zeros(len(starts))
    for i, start in enumerate(starts):
        inside = (middles >= start) & (middles < start + WINDOW)
        fits[i] = scores[:, inside].max(axis=1, initial=-1.0).mean()
    best = int(fits.argmax())
    z = (fits[best] - fits.mean()) / max(float(fits.std()), 1e-9)
    return min(float(starts[best]) + WINDOW / 2, float(len(index.text))), float(z)


def _agree(
    knots: tuple[Knot, ...],
    located: Sequence[tuple[int, float, float]],
    average: float,
) -> bool:
    """Whether the ``located`` pages tell one story: this book, in order."""
    if len(knots) < MIN_PAGES:
        return False
    slope = fit(knots)
    if not average / MAX_STRETCH <= slope <= average * MAX_STRETCH:
        return False
    off = loo_residuals(knots, slope)
    if math.sqrt(sum(r * r for r in off) / len(off)) > MAX_OFF_PAGES:
        return False
    expected = np.interp(
        [page + 0.5 for page, *_ in located],
        [k.page for k in knots],
        [k.offset for k in knots],
    )
    errors = np.abs(np.asarray([offset for _, offset, _ in located]) - expected)
    return float(np.mean(errors <= MAX_OFF_PAGES * slope)) >= MIN_AGREEING


def semantic_knots(
    paths: Paths,
    index: BookIndex,
    photos: Sequence[tuple[int, str]],
    last_page: int | None,
) -> tuple[Knot, ...] | None:
    """The knots of ``photos`` (``(page, transcription)``) by meaning.

    Empty when the pages do not agree (another book, too few photos);
    ``None`` when the model is out of reach, which says nothing of the book.
    """
    if len({page for page, _ in photos}) < MIN_PAGES:
        return ()
    cut = [_pieces(text) for _, text in photos]
    try:
        vectors = unit(embed_queries(paths, [p for pieces in cut for p in pieces]))
    except (EmbedderUnavailableError, OSError) as exc:
        _logger.warning("no page map by meaning now: %s", exc)
        return None
    ends = np.cumsum([len(pieces) for pieces in cut])
    located = [
        (page, *_place(vectors[end - len(pieces) : end], index))
        for (page, _), pieces, end in zip(photos, cut, ends, strict=True)
    ]
    knots = knots_from(located, min_z=-math.inf)
    average = len(index.text) / last_page if last_page else float(WINDOW)
    return knots if _agree(knots, located, average) else ()
