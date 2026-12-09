# book-guard -- notes for agents

Read README.md first. These are the invariants that are easy to break.

## Workflow

- Run the program before the tests: `BOOK_GUARD_ROOT=.demo python3 -m book_guard ...`
  is a full sandbox (its own ledger, photo cache and Reading folder); the
  real tree is `~/.local/share/book_guard` + `~/data/cloud/Reading`.
  `scripts/demo_photos.py` renders page photos with EXIF times from an epub
  (`--check` renders the check photo an old app sent; none is asked for);
  `process --now` (sandbox only) fakes the upload-check clock.
- Tests: `scripts/setup_dev.sh` once, then `.venv/bin/python -m pytest`
  (100% branch coverage is enforced). `book_guard/tests/conftest.py` makes
  every test hermetic -- extend it, never bypass it, when adding a path, a
  network call or a subprocess.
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
- `python -m scripts.pace_goldens` writes `app/test/fixtures/pace_goldens.json`,
  the answers the app's Dart port of the plan must match. Re-run it after
  touching `_quotas.py`, `_plan.py`, `_pace*.py` or `_ask.py`, and commit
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

## Invariants

- **The phone's number is the only page number.** No LLM reads page
  numbers, and the PC runs no OCR for one: `_inbox._record` takes the
  sidecar `page` as is (Tesseract only turns the photo upright and
  transcribes it for the grader). A page photo with no sidecar `page`
  (desktop web upload, "Send anyway", a box alone) is rejected as
  `needs number` (`_photos.NEEDS_NUMBER`), never guessed; it shows in the
  phone's failed photos and the keypad re-sends it as a `type_page`
  request. Only a zbar barcode still makes a number-less photo an ISBN
  photo. The `box` request needs the phone's `page` too. `_reader.py`,
  `_pagenum.py`, `_ocr.py` and `_pencil*.py` stay only for
  `scripts/page_truth.py` and the goldens: never call them from the inbox.
  **A corrected OCR becomes a test row**: when the sidecar's `ocr_page`
  (omitted when the OCR offered nothing) differs from `page`,
  `_page_truth.record_correction` logs an `ocr corrected` error and copies the
  photo into `Paths.page_truth_dir` with a `manifest.json` row, so
  `scripts/page_truth.py` fails until the reader is fixed. It runs inside
  the inbox pass's `exclusive` lock (the manifest has no lock of its own;
  atomic replace), is idempotent per photo, and a failure there only logs --
  photos first.
  The keypad dialog has its own digit keys (never the system keyboard,
  which once dropped a digit); its pre-fill is always editable, and a sent
  number that differs from it travels as `ocr_page` (review screen and
  `type_page` alike), so a changed pre-fill is a page-truth row.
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
- **One session at a time** (`app/lib/src/next_step.dart`): the Read tab
  offers exactly one step -- the stop while reading, else the oldest
  unfinished session's summary, else the start -- never a new start while
  one is unfinished. **Never a wait on the PC**: a queued photo or summary
  moves the tab on at once (`sendQueued(wait: false)`, `phone_view.dart`);
  a summary with the grader counts as done. One glyph and colour per step
  (`step_style.dart`). Status tiles: open sessions only (`needs-quiz`, an
  old `needs-check-photo`); the rest behind the all-sessions tile.
- **No check page** (`CHECK_DROP_DATE` 2026-11-27): a stop makes the session
  `needs-quiz`. Older photos pair as before (`_check_photos.claims_check`,
  ids unchanged); later only an old app's `check<N>_` photo is a check.
- **The app is offline-first.** Every upload goes through its outbox; it
  must keep working (photos, page numbers, summary queued) with
  the PC and the network both gone. App data lives in its support folder
  and survives `adb install -r`. An uninstall no longer loses it: everything
  durable in the store (reading position, font, drafts, outbox, captures,
  notes, journal; not the PC's snapshot nor ebook text/maps) is mirrored
  to `/sdcard/BookGuard/` (`backup_store.dart`, `MirroredStore`), and the
  dufs login to `/sdcard/BookGuard/login.json` in plain text
  (`login_store.dart`; the keystore alone dies with the app). A fresh store
  restores from it before the first screen, only filling names it lacks;
  a mirror that could not be read is never written over. It needs "all
  files access" (asked once per install; or
  `adb shell appops set com.kuhy.book_guard_app MANAGE_EXTERNAL_STORAGE allow`).
- **Haiku only, then local.** Every Claude call defaults to
  `DEFAULT_MODEL = "haiku"`; another model only via an explicit per-run
  `--model`. Never a config value. Only when Claude fails (outage, usage
  cap) does the fallback in `_local.py` (ollama) answer: `LOCAL_MODEL`
  (`qwen3:32b`) re-casts *all* grading votes (`_votes.py`: no Claude call
  while `claude_down.json` names a reset ahead), `LOCAL_VISION_MODEL` reads a
  contents photo -- constants too. The local grader gets `local_reminder`
  appended (Haiku never): its topic flag + a quoted contradiction decide its
  vote (`_votes.flagged_pass`); with photos only, a fail is unanimous. Re-run `scripts/replay_verdicts.py
  --local` (the reader's real summaries) and `grader_suite.py --local`
  after changing either model.
- **Isolated Claude calls.** `_claude.ask` runs the CLI with
  `--setting-sources "" --tools "" --strict-mcp-config` from `cwd=/`, images
  as base64 blocks. Long free text goes after `---TEXT---`, never inside JSON.
- **The ledger is the only value-carrying state**, HMAC-signed with the shared
  `/etc/workout-locker/hmac.key`. screen-locker and steam-backlog-enforcer
  read `credit` rows with `detail.bonus == "1"`, dated by `detail.ended_at`.
  The rule (`_bonus.py`), from `QUOTA_SWITCH_DATE` (2026-10-12): the day's
  credited pages reach the day's requirement (`Pace.ask.bonus_at`: quota
  after surplus moves + weekend debt share, ceil; on a sick day the
  requirement it would have had, never 0 by sickness), stamped on the crossing
  row, one per day; a day asking 0 gets a zero-page `bonus:auto:<day>` row
  from the periodic runs (`_autogrant.py`: inbox pass, lock gate), once;
  before the switch 15 pages + 15 min, or 10 + 10 when on pace --
  judged at credit time. Consumers cannot judge pace, so a rule change
  reaches old rows only via `regrant` (zero-page `bonus:<id>` row).
  Changing that contract means changing both consumers in the same session.
- **Progress rows are inert** (`_progress.py`): each credit writes a signed
  `progress:<day>:<done>:<target>` row (`amount` 0) for a later `earned_time`
  to pay the bonus in proportion. Nothing here may read one -- decision,
  balance and debt come from `credit` rows; a failed write only logs.
- **Quotas** (`_quotas.py`, `_plan.py`): from the switch Tue-Thu 15, Mon/Fri
  30, Sat/Sun 50, weekends capped at 60. From `RESPLIT_DATE` (2026-10-18)
  **one number a day**: each morning re-splits what is left of the month by
  weight over the days left (`_resplit_mornings`); today's share is the
  requirement, the lock and the bonus alike. Days before it replay the old
  rules exactly (surplus off Mon-Fri, debt onto weekends, the 20-page pass)
  -- never re-split the days before a switch.
- **Both ends of a paper session count** (`_sessions.Session.pages` =
  stop - start + 1; a stop on the start page is 1 page, unless it comes under
  50 s after the start: then it is the start retaken). The old check page:
  start..stop inclusive (`check_page_for` = Dart `checkPageFor`, pinned in
  `test_core_inclusive.py`, `local_session_test.dart`). In-app sessions keep end - start (their end
  is the first page not read). Rows written under this rule carry
  `detail.counting == "inclusive"` (`_quiz.record_verdict`); every older
  `session:<sha16>-<sha16>[#n]` credit gets exactly one signed +1 top-up,
  `inclusive:<id>` (same `day` and `detail.ended_at`, `detail.topup_of`, no
  bonus), from `book-guard backfill-inclusive [--dry-run]`
  (`_inclusive.py`, idempotent). Never top up a stamped row, never run
  `regrant` from it. The grading prompt was moved to match without a
  `grader_suite.py` re-run: re-run it.
- **The lock asks one question** (`_state._one_number`, `_pace.kept`): did
  yesterday keep its number? Missed -> locked until today's number is in.
  Kept = asked 0, read it, or carries the bonus. The timer only fires at the
  day boundary and the morning-carrot expiry; never add daytime hours.
- **Sick days never shrink the target** (`sickdays` pool, `_resplit.py`): a
  sick day asks 0 and never locks, and from `RESPLIT_DATE` it has no weight
  in the morning split, so its share moves to the days left; the month's
  target (1000) and the year balance stay whole, and what the old rules put
  in `MonthPlan.excused` (days before the resplit) is owed again from its
  morning. Never change the days before the resplit. The gate's verdict
  checks it first ("today is a sick day"). Every `compute_pace` caller
  passes `sick=` explicitly; the Dart port mirrors it (goldens). "Sick"
  here means `sickdays.stands_down(LOCKER_BOOK, day)`: a sick day that
  *keeps* `book` is a normal day, past or today (quota, debt, lock, bonus).
  `_sick.standing_down()` is the one read of the pool; never call
  `sickdays.sick_days()` elsewhere, or the gate and the bonus disagree.
- **An eased day** (`ease:<day>` row, `_actions.ease_day`, `_ease.py`):
  from `RESPLIT_DATE` its morning share is lowered by `amount` pages (floor
  0), read from the ledger inside `_pace._plan` so lock, bonus, `ask`, state
  JSON and the app all see one requirement. The pages are owed, not
  forgiven: the next morning re-splits what was not read, the month target
  and year balance stay whole (like sick days), the app gets
  `pace_inputs.eased` and its port mirrors it (goldens). It never rewrites a
  credit row; a bonus already stamped stays as it is (`regrant` is the
  user's call).
- **Photos always first: indexing never runs in the photo pass.** A book
  file in `Reading/books/` is only marked `uploaded` by `process`, which
  starts `book-guard-index.service` (idle CPU/IO, resumable checkpoints)
  without waiting; `book-guard index` does the work under its own
  `index.lock`, never the ledger's `write.lock`. A page photo must never
  wait on an ebook being embedded, nor on a grade: `summary` requests are
  `book-guard-grade.service`'s (`_grade_pass.py`, `grade.lock`).
- **Nothing credits without the grader** -- except a summary (150+ chars)
  that neither Claude nor the local model graded for `GRADER_GRACE` (5 min):
  `quiz_one` credits it with `detail.graded == "0"` (a local call gets the
  grace left, floor 45 s: `_local.leash`). `detail.grader` names
  who judged a graded row (`claude:<model>` / `local:<model>`). The MCP server and the
  app's request files are read-only / route through `_grading.quiz_one`.
  The one other way is the owner's CLI `book-guard accept SESSION --reason`
  (`_accept.py`): credits a needs-check/needs-quiz session as it stands via
  `record_verdict`, `detail.grader == "manual"`, `graded == "0"`; it
  overrides the speed floor (`MIN_SECONDS_PER_PAGE`, 35 s since 2026-11-23;
  the retake window is its own `RETAKE_SECONDS`, 50) only with
  `--ignore-floor`, which marks the row `detail.floor == "waived"`. No
  app/MCP route to either.
- **A summary fails only off-topic or for a contradiction** (`_prompt._rules`;
  2026-11-27: all 7 real fails before were false), never on what the grader
  cannot verify. A fail names 1-3 topics (never answers); rewrites are
  unlimited (`<sid>#2`, ...). Re-run `scripts/grader_suite.py` after it.
- **A start without a photo is CLI-only** (`book-guard start --page N --at
  ISO --reason`, `_manual_start.py`): a signed `start:` row, read back as a
  text-less page record by `_manual_pages.pages` -- every session builder
  input goes through it, never bare `usable_pages`. `--at` today, not
  future, after the last stop; `--page` above it; refused while a start is
  open. Judged as any session from the stop on; its verdict row carries
  `detail.start == "manual"`. The next real photo of the same page replaces
  it (`manual start replaced` in the error log). No app/MCP route.
- **The PC never deletes the record**: the ledger, `Reading/processed/`,
  `Reading/thumbs/`, `Reading/sessions/`, `notes.json`, `ebook_sessions.json`
  and `summaries.json` (full summaries; the ledger row keeps `summary[:1000]`)
  only grow. A note edit keeps the replaced text under `previous`; an empty
  edit is refused, never a delete. Only the phone prunes (its 40 newest
  photos); the Library shows older ones from the PC's thumbs.
- **One writer at a time**: every read-modify-write of the ledger, the
  photo cache, `notes.json` or `summaries.json` happens inside
  `_flock.exclusive` -- never nested (a second `exclusive()` in the same
  process deadlocks; use the `*_unlocked` helper inside a held lock).
- **EXIF capture time is the session clock**: DateTimeOriginal, falling back
  to IFD0 DateTime + OffsetTime (what the Android camera intent writes).
- **Never ship a penalty before its reward**: the 19:00 / 4h base cuts in the
  consumers are date-gated to `GATE_START_DATE`.
- **In-app reading is credited in estimated paper pages** (`_ebook_map`,
  `_ebook`, `_ebook_sessions`): the PC's private map
  (`data_dir/ebook_maps/`) decides the pages, never the copy on the share
  or the app's numbers; the session clock is wall-clock from opening the
  reader (once its place has loaded) to leaving it -- a running start
  survives an app kill for 6 h; it never overlaps a countable paper
  session. The app's
  `ebook_map.dart` floors exactly like `_ebook_map.page_coordinate`
  (`app/test/fixtures/ebook_map_goldens.json`; regenerate with
  `BOOK_GUARD_WRITE_GOLDENS=1` on `test_core_ebook_map.py`). Served text
  offsets are Python code points = Dart UTF-16 units (astral -> U+FFFD).
  The photo grading prompt is pinned byte for byte (`test_core_prompt_pin`).

## Layout

- `book_guard/` -- the gate (CLI, lock, inbox, grading, index, MCP).
- `app/` -- the Flutter client (Android + web). Desktop = web build served by
  `bin/book_guard_desktop.dart` on :8773, which proxies `/dav` to dufs with
  the `bookguard` login. Never add a GTK `linux/` target.
- systemd user units at the repo root; `install.sh` installs them.

## Commands

Python gate at the root (`book_guard/`, venv from `scripts/setup_dev.sh`) plus
the Flutter client in `app/`. The gate runs as a live systemd daemon from this
tree: never restart it from a test run.

- run: `BOOK_GUARD_ROOT=.demo .venv/bin/python -m book_guard --help` | sandbox CLI; the daemon is the systemd units (`install.sh`)
- test: `scripts/setup_dev.sh && .venv/bin/python -m pytest -q && scripts/app_test_all.sh` | app suite in slices; one slice per call: `scripts/app_test_all.sh 1/6` .. `6/6`
- test-changed: `scripts/test_changed.sh`
- lint: n/a: dropped (kuhy, 2026-11-27)
- coverage: n/a: dropped (kuhy, 2026-11-27)
- coverage-gaps: n/a: dropped (kuhy, 2026-11-27)
- deploy: `scripts/deploy.sh`
