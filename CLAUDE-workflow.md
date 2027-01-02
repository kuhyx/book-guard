# book-guard -- workflow notes for agents

Split out of `CLAUDE.md` (`AGENTS.md`) to keep it short; read both.

## Running and testing

- Run the program before the tests: `BOOK_GUARD_ROOT=.demo` with
  `dart run bin/book_guard.dart ...` in `packages/book_guard_pc` (or
  `python3 -m book_guard ...`) is a full sandbox (its own ledger, photo cache and Reading folder); the
  real tree is `~/.local/share/book_guard` + `~/data/cloud/Reading`.
  `scripts/demo_photos.py` renders page photos with EXIF times from an epub
  (`--check` renders the check photo an old app sent; none is asked for);
  `process --now` (sandbox only) fakes the upload-check clock.
- Tests: `scripts/setup_dev.sh` once, then `.venv/bin/python -m pytest`
  (100% branch coverage is enforced). `book_guard/tests/conftest.py` makes
  every test hermetic -- extend it, never bypass it, when adding a path, a
  network call or a subprocess.
- After a change to the lock window or to what opens it:
  `packages/book_guard_gate/scripts/verify_nested.sh` runs the real programs,
  Dart and Python, on a screen of their own. Look at its pictures too.
- `scripts/grader_suite.py [MODEL]` is the adversarial check of the local
  page reader and the grader on a real model (needs the sandbox demo
  session). Re-run it after touching `_quiz.py`, `_anchor.py` or the prompts.
- `scripts/page_truth.py` runs the page reader on real labelled photos
  (`~/data/book-guard_binaries/page_truth/manifest.json`) and exits 1 on a
  wrong number. Re-run after touching `_ocr.py`, `_pagenum.py` or
  `_reader.py`. The same manifest drives the app's on-device check:
  `adb push` it to `/sdcard/Android/data/com.kuhy.book_guard_app/files/page_truth/`,
  `touch .../run` (chmod 666), launch the app, read `page_truth {...}` lines
  from logcat (the app's own files are not adb-readable).
- A stored photo of any age (a stale start, say) is staged the same way:
  `adb push` the JPEG and a `manifest.json` (`[{file, label, taken_at}]`) to
  `.../files/stage_capture/`, then launch the app; it keeps each as a camera
  capture with that time and empties the folder (`capture_stage.dart`).
- `python -m scripts.pace_goldens` writes `packages/book_guard/test/fixtures/pace_goldens/`,
  the answers the app's Dart port of the plan must match. Re-run it after
  touching `_quotas.py`, `_plan.py`, `_resplit.py`, `_pace*.py` or `_ask.py`, and commit
  the fixture with the change (`test_pace_goldens_are_current` fails on a
  stale one).
- Heavy commands run under `~/.claude/scripts/capped.sh`; indexing a book
  needs `CAP_MEM=4G`.
- Never run a bare `flutter build apk` (release or debug); use
  `scripts/build_apk.sh aot|aot-debug` then `apk|apk-debug` (with
  `native`/`native-debug` between them after a dependency change), each call
  under 60 s. The script calls plain `gradlew` with a shared `PROPS` array (never `flutter build apk`), keeping the AOT task up-to-date.
- Never run a bare `flutter test` (or `flutter test -j 1`) over the whole
  `app/test` tree: the suite is ~800 tests in ~115 files, each file costs
  ~1.3 s to load, and one process holds a build slot for over 2 min (measured
  2026-12-09: 137 s at `-j 1`; no single slow test, so it cannot be tuned
  under 60 s). Use `scripts/app_test_all.sh` (6 slices, whole suite 41 s, each
  slice holds the slot ~7 s), or `scripts/app_test_all.sh K/6` for one slice, or
  name a few test files. Pinned by `test_scripts_app_test_all.py`.

## The pencilled-digit model

The one model allowed is the small local digit network for a *pencilled*
number (`_pencil*.py`, weights `app/assets/pencil_digits.bin`, Dart port
`app/lib/src/pencil_*.dart`, goldens `pencil_goldens.json`): no LLM, no
network, never auto-accepted -- its answer only pre-fills the keypad the
user confirms with one tap. It runs even when Tesseract found a number,
and a Tesseract hit it contradicts is dropped (a pencilled 237 once came
back a one-tap 234; `PageScan.withPencil`). The phone runs it; the inbox no longer does
(a record's `pencil_page` stays in the cache and `state.json` for old
rows). Doubt is `None`, not a guess. After touching it re-run
`scripts/page_truth.py` (rows with a `pencil` key; run a slice at a time:
`... page_truth.py DIR 18:24`) and `python3 -m scripts.pencil_goldens`;
retraining is `scripts/train_pencil.py` (chunks under 60 s).
