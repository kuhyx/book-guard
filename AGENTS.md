# book-guard -- notes for agents

Read README.md first. These are the invariants that are easy to break.

## Workflow

Full notes, read before a run, a device check, a build or a golden:
`CLAUDE-workflow.md`. The rules most often broken:

- Run the program before the tests, in the sandbox (`BOOK_GUARD_ROOT=.demo`).
  `book_guard/tests/conftest.py` keeps tests hermetic: extend it, never bypass it.
- After touching `_quotas.py`, `_plan.py`, `_resplit.py`, `_pace*.py` or
  `_ask.py`: `python -m scripts.pace_goldens`, commit the fixture with it.
- Never run a bare `flutter test` on the whole tree, nor a bare `flutter
  build apk`: use `scripts/app_test_all.sh` and `scripts/build_apk.sh`.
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
  number (`_pencil*.py`): no LLM, no network, never auto-accepted -- it only
  pre-fills the keypad (details: `CLAUDE-workflow.md`).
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
  requirement, the lock and the bonus alike. From `BANK_DATE` (2026-12-10)
  a surplus is **banked**, not spread (`_resplit._draw`): it pays the next
  days' shares in order, a covered day asks 0; debt still re-splits; a month
  starting after it opens its bank with the carried credit. Days before a
  switch replay their old rules exactly -- never re-split them.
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
- **The lock asks yesterday's number, then today's at 11:00** (`_daily_lock`):
  missed yesterday -> locked until today's number is in. From `LOCK_SLOT`
  an unread count of today locks too (sick, free, escaped days exempt).
  The 11:00 timer and the resume hook `book-guard-resume` start the service.
  Never add other daytime hours.
- **Sick days never shrink the target** (`sickdays` pool, `_resplit.py`): a
  sick day asks 0 and never locks, and from `RESPLIT_DATE` it has no weight
  in the morning split, so its share moves to the days left; the month's
  target (its goal) and the year balance stay whole; `MonthPlan.excused`
  (days before the resplit) is owed again. Never change those days. The
  gate's verdict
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

- run: `BOOK_GUARD_ROOT=.demo .venv/bin/python -m book_guard --help` | sandbox CLI
- test: `scripts/setup_dev.sh && .venv/bin/python -m pytest -q && scripts/app_test_all.sh` | one app slice per call: `scripts/app_test_all.sh K/6`
- nightly: `scripts/nightly.sh`
- gate-steps: `scripts/gate_steps.sh` | the `test` gate as steps under 60 s
- test-changed: `scripts/test_changed.sh`
- lint: n/a: dropped (kuhy, 2026-11-27)
- coverage: n/a: dropped (kuhy, 2026-11-27)
- coverage-gaps: n/a: dropped (kuhy, 2026-11-27)
- deploy: `scripts/deploy.sh` | skips unchanged steps; `DEPLOY_FORCE=1` redoes all
