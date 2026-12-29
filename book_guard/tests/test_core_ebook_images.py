# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Where a PDF's pictures stand in the served text (``_ebook_images``)."""

from __future__ import annotations

from book_guard._booktext import normalise
from book_guard._ebook_images import Rect, merged, pictures

FILL = "Enough words on this page to be sure that it is a page with text. " * 6


def line(top: int, text: str) -> str:
    return f'<text top="{top}" left="50" width="300" height="12" font="0">{text}</text>'


def image(left: int, top: int, width: int, height: int) -> str:
    return (
        f'<image top="{top}" left="{left}" width="{width}" height="{height}"'
        ' src="book-1_1.jpg"/>'
    )


def page(*items: str) -> str:
    return (
        '<page number="1" position="absolute" top="0" left="0" height="800"'
        f' width="600">\n{"".join(items)}\n</page>\n'
    )


def test_a_picture_stands_before_the_paragraph_under_it() -> None:
    raw = f"First  words\nof &.\n\nCaption one\n\n{FILL}\n\f\n\nNext page\n\nEnd\n\f"
    text = normalise(raw)
    xml = page(
        line(100, "First <b>words</b>"),
        line(114, "of &amp;."),
        image(50, 150, 300, 200),
        line(360, "Caption one"),
    ) + page(image(50, 20, 300, 100), line(200, "Next page"), line(300, "End"))
    found = pictures(xml, raw, text)
    assert [(p.page, p.at) for p in found] == [
        (0, text.index("Caption one")),
        (1, text.index("Next page")),
    ]
    assert found[0].rect == Rect(50, 150, 350, 350)


def test_a_picture_inside_a_paragraph_waits_for_its_end() -> None:
    raw = "One line\nand its rest\n\nAfter\n\f"
    text = normalise(raw)
    xml = page(
        line(100, "One line"), image(50, 130, 100, 90), line(230, "and its rest")
    )
    assert [p.at for p in pictures(xml, raw, text)] == [text.index("After")]


def test_a_picture_under_the_last_words_ends_the_book() -> None:
    raw = "Only words\n\f"
    text = normalise(raw)
    xml = page(line(100, "Only words"), line(130, " "), image(50, 200, 100, 90))
    assert [p.at for p in pictures(xml, raw, text)] == [len(text)]


def test_a_line_the_text_spells_otherwise_is_passed_over() -> None:
    raw = "Known line\n\nThen this\n\f"
    text = normalise(raw)
    xml = page(line(100, "Known line"), line(130, "hyphen-"), image(50, 200, 100, 90))
    assert [p.at for p in pictures(xml, raw, text)] == [text.index("Then this")]


def test_icons_and_the_scan_of_a_page_with_text_are_left_out() -> None:
    raw = f"{FILL}\n\f"
    xml = page(
        image(0, 0, 600, 800),
        line(100, FILL),
    ) + page(image(10, 10, 20, 20), image(10, 100, 300, 8))
    assert pictures(xml, raw, normalise(raw)) == []


def test_a_page_that_is_one_picture_is_kept_cut_to_the_page() -> None:
    raw = "\fText\n\f"
    found = pictures(page(image(-5, -5, 620, 820)), raw, normalise(raw))
    assert [(p.at, p.rect) for p in found] == [(0, Rect(0, 0, 600, 800))]


def test_strips_that_touch_are_one_picture() -> None:
    strips = [Rect(0, 0, 100, 50), Rect(0, 100, 100, 150), Rect(0, 52, 100, 98)]
    apart = Rect(300, 0, 400, 50)
    assert merged([*strips, apart]) == [Rect(0, 0, 100, 150), apart]
