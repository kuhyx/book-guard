# In-app reading: rules for the code

What the reader sees of it: `DOCS-in-app-reading.md`.

**In-app reading is credited in estimated paper pages** (`_ebook_map`,
`_ebook`, `_ebook_sessions`): the PC's private map
(`data_dir/ebook_maps/`) decides the pages, never the copy on the share
or the app's numbers; the session clock is wall-clock from opening the
reader (once its place has loaded) to leaving it or the app (hidden =
sent; too little to send is paused, kept 10 min) -- a running start
survives an app kill for 6 h; it never overlaps a countable paper
session. Reads of one book at most `JOIN_GAP` (10 min) apart, going on
from the same page, show as one session (`_ebook_credit.joined`, views
only: each read keeps its ledger row); the app judges its pace over the
same whole (`joinGap` in `ebook_models.dart`: change both). The app's
`ebook_map.dart` floors exactly like `_ebook_map.page_coordinate`
(`packages/book_guard/test/fixtures/ebook_map_goldens.json`; regenerate with
`BOOK_GUARD_WRITE_GOLDENS=1` on `test_core_ebook_map.py`). Served text
offsets are Python code points = Dart UTF-16 units (astral -> U+FFFD).
A read counts to the first line on screen, but to the story's end once its
last line shows (`BookScroll.readOffset`): the last screen can't scroll up,
so a book read to the bottom stopped at 215/216 (2027-01-01). If that alone
makes the read too fast, it counts to the top of the screen (`countedTo`).
After a read sent to the end, the next one starts there (`readToEnd`). The
end is `last_page + 1`: it counts pages; show and record `Session.shown_end`.
A foreign-language ebook is matched by meaning (`_ebook_semantic`), a
PDF's pictures cut out (`_ebook_pictures`, listed beside the text: its
offsets stay), in the index run only, never in the photo pass.
