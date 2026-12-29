# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""In-app reading with an ebook in another language than the paper copy.

The "translation" is a letter cipher: no word stem survives it, and the
stand-in for the multilingual model reads through it.
"""

from __future__ import annotations

from datetime import timedelta
import json
from typing import TYPE_CHECKING

import pytest

from book_guard import _ebook, _ebook_semantic, _embed
from book_guard._actions import process
from book_guard._cli import main
from book_guard._ebook_locate import Knot
from book_guard._indexer import INDEX_UNIT
from book_guard.tests._ebook_helpers import TEXT, middle, ocr
from book_guard.tests._flow_helpers import ISBN13, T0, add_book, rec, seed_photos

if TYPE_CHECKING:
    from collections.abc import Callable

    from book_guard._embed import Vector
    from book_guard._paths import Paths

LETTERS = "abcdefghijklmnopqrstuvwxyz"
CIPHER = str.maketrans(LETTERS, LETTERS[13:] + LETTERS[:13])
"""Its own inverse: a second pass gives the first text back."""
PAGES = (9, 30, 51, 77, 100)


def photograph(paths: Paths, shown: dict[int, int]) -> None:
    """Photos of ``{printed page: the page whose text it carries}``."""
    seed_photos(
        paths,
        *(
            rec(
                f"p{page}",
                page,
                T0 + timedelta(days=i),
                text=ocr(text).lower().translate(CIPHER),
            )
            for i, (page, text) in enumerate(shown.items())
        ),
    )


@pytest.fixture
def asked(bg_paths: Paths, monkeypatch: pytest.MonkeyPatch) -> list[int]:
    """A book with a foreign ebook; how many texts each model call got."""
    add_book(bg_paths, pages=120)
    _embed.build(bg_paths, ISBN13, TEXT, source="book.epub")
    calls: list[int] = []

    def multilingual(paths: Paths, texts: list[str]) -> list[Vector]:
        calls.append(len(texts))
        return _embed.embed_queries(paths, [t.translate(CIPHER) for t in texts])

    monkeypatch.setattr(_ebook_semantic, "embed_queries", multilingual)
    return calls


def test_a_file_in_another_language_gets_a_map(
    bg_paths: Paths, asked: list[int]
) -> None:
    photograph(bg_paths, {page: page for page in PAGES})
    assert _ebook.refresh(bg_paths)
    assert len(asked) == 1
    found = _ebook.load_map(bg_paths, ISBN13)
    assert found is not None
    assert found.photos == len(PAGES)
    for page in (20, 51, 90):
        assert abs(found.pages.page_at(middle(page)) - page) <= 1
    assert not _ebook.refresh(bg_paths)
    assert len(asked) == 1


def test_another_book_is_refused_once_until_a_new_photo(
    bg_paths: Paths, asked: list[int]
) -> None:
    wrong = {9: 80, 30: 12, 51: 60, 77: 100, 100: 33}
    photograph(bg_paths, wrong)
    assert not _ebook.refresh(bg_paths)
    assert not _ebook.refresh(bg_paths)
    assert len(asked) == 1  # the refusal is remembered
    assert _ebook.state_info(bg_paths, ISBN13) is None
    photograph(bg_paths, {**wrong, 110: 20})
    assert not _ebook.refresh(bg_paths)
    assert len(asked) == 2


def test_three_pages_are_too_few_to_match_by_meaning(
    bg_paths: Paths, asked: list[int]
) -> None:
    photograph(bg_paths, {page: page for page in PAGES[:3]})
    assert not _ebook.refresh(bg_paths)
    assert asked == []


def test_a_missing_model_is_asked_again(
    bg_paths: Paths,
    asked: list[int],
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    photograph(bg_paths, {page: page for page in PAGES})
    with monkeypatch.context() as patch:

        def gone(_paths: Paths, _texts: list[str]) -> list[Vector]:
            raise _embed.EmbedderUnavailableError(_embed.NO_FASTEMBED)

        patch.setattr(_ebook_semantic, "embed_queries", gone)
        assert not _ebook.refresh(bg_paths)
    assert "no page map by meaning now" in caplog.text
    assert _ebook.refresh(bg_paths)
    assert len(asked) == 1


def test_the_photo_pass_leaves_the_model_to_the_index_run(
    bg_paths: Paths,
    asked: list[int],
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    def offered() -> object:
        return json.loads(bg_paths.state_file.read_text("utf-8"))["book"]["ebook"]

    photograph(bg_paths, {page: page for page in PAGES})
    kicked: list[str] = []
    monkeypatch.setattr("book_guard._actions.kick", kicked.append)
    process(bg_paths, now=0.0)
    assert INDEX_UNIT in kicked
    assert asked == []
    assert offered() is None
    # No book file waits: the run is only for the map, and publishes it.
    assert main(["index"]) == 0
    assert "in-app reader: page map ready" in capsys.readouterr().out
    assert offered() is not None
    kicked.clear()
    process(bg_paths, now=0.0)
    assert INDEX_UNIT not in kicked


# -- which matches are believed -----------------------------------------------


def _believed(
    offset_of: Callable[[int], float], pages: tuple[int, ...] = PAGES
) -> bool:
    located = [(page, float(offset_of(page)), 3.0) for page in pages]
    rising = [
        Knot(int(offset), page + 0.5)
        for i, (page, offset, _) in enumerate(located)
        if all(offset > before for _, before, _ in located[:i])
    ]
    return _ebook_semantic._agree(tuple(rising), located, average=1500)


def test_pages_on_a_line_are_believed() -> None:
    assert _believed(lambda page: page * 1500 + (page % 2) * 1500)


def test_close_pages_of_another_book_are_not() -> None:
    # In order and near a line, but 20,000 characters to a page.
    assert not _believed(lambda page: page * 20_000, (9, 11, 12, 14))


def test_rising_but_scattered_pages_are_not() -> None:
    spots = {9: 1000, 30: 2000, 51: 3000, 77: 150_000, 100: 151_000}
    assert not _believed(lambda page: spots[page])


def test_too_many_strays_are_not() -> None:
    strays = {40: 5, 60: 6, 80: 7}
    pages = tuple(sorted((*PAGES, *strays)))
    assert not _believed(lambda page: strays.get(page, page * 1500), pages)


def test_a_short_last_piece_is_not_matched() -> None:
    line = "word " * 70  # 349 characters once trimmed
    assert len(_ebook_semantic._pieces(line + "tail")) == 1
    assert len(_ebook_semantic._pieces(line + line)) == 2
    assert _ebook_semantic._pieces("tail") == ["tail"]
