# `book-guard` locks the PC when you trail your pace

`book-guard` locks the PC while you trail this month's pace in **paper** books.
It joins `screen-locker`, `leetcode-guard`, `diet-guard`, and `wake-alarm` as the sixth of its kind.
They all share one lock window from [`gatelock`](https://github.com/kuhyx/utils/tree/main/gatelock).
They share one `HMAC` key, a free day pool, and a sick day pool.

## These steps prove that you read

No one can prove that you read a paper book.
But these steps make a fake read cost more than a real one.
Here, the tag of a page means the count that it shows, like 42.

1. **Start**: you take a photo of the first page, with its tag in view.
2. **Stop**: you take a photo of the last page you read.
   The count holds both ends: pages read = stop page - start page + 1.
   A stop on the start page gives 1 page.
3. **Check**: then you take a photo of one more page, which `book-guard` picks.
   It draws that page by chance from the start page to the stop page.
   The draw can pick both ends.
   A hash of the photos sets the draw.
   So you can't learn the page too soon.
4. **Summary**: you write 3-5 sentences in your own words, in Polish or English.

## The phone reads the page tags on its own

**Page tags never need Claude, the PC, or a network.**
The phone reads each photo on its own with `Tesseract4Android`.
It reads with the English pack that ships with the app.
It turns the photo up straight by its *text*.
`EXIF` gets it wrong when the phone points straight down at a book.
Then the phone shows the page tag that it found in a box.
You can tap a new one, or drag a box round the right one.
You never type the page tag.

A queue on the phone holds each photo and its side note.
That note holds the box of the tag.
The same queue holds each summary and each error.
The queue sends all of it to `~/data/cloud/Reading/` through `dufs`.
It sends it as soon as the PC can take it.
When offline, the app joins the start and the stop in a session.
It does that the *exact* same way the PC will.
Then a stop shows the summary at once.
The app keeps your start until you send a stop.
It keeps the start when the PC drops the photo of it.
It keeps the start when you take the app off and install it again.
For that, the app must see all files on the phone.
If it can not, the top bar shows a small card sign.
You tap the sign, and then you turn the switch on.
Since 2026-11-27, the app skips the check page.

**The PC takes the phone's page tag as the page.**
The `.path` job takes it as is in a few seconds.
`Tesseract` just turns the photo up straight.
It also writes out its text for the grader.
**The PC knows no other page tag.**
The PC never reads a page tag on its own.

The PC fails a photo with no page tag as `needs number`.
The PC makes no guess.
The web app on the desktop sends such photos, and so does `Send anyway`.
The phone shows it in its list of failed photos.
From there, the keys of the phone send the page tag again.
`zbar` still reads the bar codes of an `ISBN`.

You may fix the page that the phone's `OCR` gave you.
In that case, the note's `ocr_page` does not match its `page`.
The PC logs an `ocr corrected` error for it.
It adds the photo as a new row of `scripts/page_truth.py` in `~/data/book-guard_binaries/page_truth/`.
So that check shows a fail until the `OCR` gets a fix.

A small local net on the phone can read page tags in pencil.
It lives in `app/assets/pencil_digits.bin` and needs no `LLM`.
It puts its guess in the keys first.
But the app never takes its guess on its own.

Claude grades the summaries and reads the contents pages, and it does no more.
Claude runs `Haiku`, but `--model` picks a new one for one run.
When Claude goes down, the PC holds those jobs.
The app shows the time when Claude went down.

The `EXIF` time of each photo sets the clock of the session.
The PC drops pages that take less than 35 seconds each.
At that speed, you just flip them.
It takes a quick stop on the start page as a new start photo.
Quick means less than 50 seconds.

## The grader reads the text of the book

A book may have an ebook file.
Then the grader reads the book's own text for that stretch.
The file can take any form, like `epub`, `mobi`, `azw3`, or `fb2`.
It can also take `pdf`, `djvu`, `docx`, and more.
The PC finds the pages from the photos in that text.
It finds them with embeddings that work in all tongues.
So a Polish paper book can find its place in an English `epub`.
Then `Haiku` gets the whole text from the start mark to the end mark.
It does not get a few bits of text from a search.
With no file, the grader checks the summary on just the three photos.

In each case, the grader fails no summary for facts it can't check.
It can check just the text that it got.
A clear clash fails a summary.
The grader also fails a summary of the wrong book or the wrong part.
The grader never fails a summary for missed facts or broad themes.
It also lets claims pass that the photos show too.
On 2026-11-27, a check of all 7 real fails found each one false.

With the PC off, [the phone gives a hint](DOCS-phone-fallback.md).

## The ledger keeps each passed session

A passed session adds a signed `credit` row to `~/.local/share/book_guard/ledger.json`.
A failed summary tells you what it lacks: 1-3 themes from those pages.
It never tells you the facts to write.
You can write it once more and send it each time that you need.
The app puts the old text back in the box for you.
The grader weighs each new try in a kind way.
It checks just that the new try now holds those themes.
Each fail leaves a `reject` row, like `<session>`, `<session>#2`, and `#3`.
A `credit` row ends the chain.

At times Claude can't grade the summary.
Its site may crash, or your plan may hit its cap.
Then a local model on `ollama` grades the summary at once: `qwen3:32b`.
Its row shows `detail.grader == "local:qwen3:32b"`.
A small PC gets no local model.
The PC may also lose that model for 5 minutes.
Just then, the PC gives credit with no grade.
It does this for each summary that holds 150 chars or more.
Its row shows `detail.graded == "0"`, and it earns the bonus too.
So Claude can never make the app of no use.
A photo of a contents page takes the same path, down to `qwen3-vl:30b-a3b-instruct`.

### You can read the ebook in the app

A book with an ebook file also lets you read it in the app.
The `Read` tab shows a "Read in app" button for it.
The PC counts those reads in rough paper pages.
It counts the pages of the book that you set up in the tool.
The ebook may well have a new print or a new tongue.
So the PC maps its text to paper pages through your photos.
The PC finds the text of each photo in the ebook.
It weighs word stems by `idf` in spans of 1800 chars.
The map draws straight lines through those points.
It adds the two ends of the text as points too.
The last end marks the last page of your book.
The map needs at least 3 found pages.
A file in a new tongue needs 4, as the PC then goes by sense.
`book-guard ebook-map` prints the points and the error in pages.

The PC serves the text and the map as `Reading/ebooks/<isbn>.txt` and `.map.json`.
The PC also cuts the images out of a PDF.
It can't cut out a chart that the PDF draws with lines.
The app shows each image in its place.
A tap on it fills the screen.
The app keeps all of this for offline use.
The read screen starts a session, and the phone keeps it at once.
You leave it with a slide to the left, the back key, or `Escape`.
Then the app queues an `ebook_session` request through its queue.
The session counts plain wall clock time from start to end.
The app takes up a killed session for up to 6 hours.
The phone drops the session if you read less than one page.
It also drops it past 6 hours, or at less than 35 seconds a page.

The PC counts the pages once more with its own copy of the map.
It stores the session in `ebook_sessions.json`, and it only adds to that file.
From then on, the PC treats it like each other session.
It gets 35 seconds a page, 6 hours at most, and no check page.
The grader checks the summary on the *exact* text that the screen showed.
It earns credit and the bonus in the same way.
The app shows its pages as `≈ p.` in each place.
Its ledger row has `detail.source == "ebook"` and `detail.estimated == "1"`.
It can't share time with a paper session.
The PC drops a paper session that spans it later.

## Each PC holds the same ledger

Each PC sends its ledger rows to Firebase.
It also takes the rows of the other PCs.
So a second PC counts the pages that the first one gave credit for.
`book-guard sync` does one such run, and `book-guard-sync.service` runs that command.
Each photo pass starts that job, and each grade does too.
The lock runs a pass each 30 seconds.
So a pass on one PC ends the lock of the other PC.
That lock needs about a minute for it, and no help from you.
The network holds up no pass.
The gate runs one sync of its own just before it makes its choice.
A failed sync just warns, and the gate then reads the local file.
Each PC signs its rows with its own key, `/etc/workout-locker/hmac.key`.
So a PC signs each row that it takes once more.
It keeps the `entry_id`, the time, and the device of that row.
It puts the row at its own time in the file.
The text in `~/.config/crdt-sync/password` seals each row before it leaves the PC.
Firebase can read just the `entry_id` and the time of a row.
A new PC needs no key copy.
Its first sync makes its session from the session of a guard like `diet-guard`.
A PC with no `~/.config/crdt-sync/firebase.json` runs no sync.
A test root, set by `BOOK_GUARD_ROOT`, runs no sync too.

## A new file holds the rules

[`DOCS-rules.md`](DOCS-rules.md) holds the rules for the pace, the lock, and the bonus.
It also holds the evening mode.

## These commands run the tool

```bash
book-guard search "Atomic Habits"      # it finds an `ISBN` by the book's name
book-guard add 9780735211292 --file ~/Downloads/atomic.epub
book-guard pages 320                   # it sets the last page of *your* own book
book-guard status                      # it shows the state, and `status --json` gives `JSON`
book-guard quiz                        # you write the summary that waits
book-guard accept SESSION --reason R   # it gives the session credit by hand, with no check or summary
                                       #   it signs the row with grader `manual`, and no speed rule stops it
book-guard ask --week                  # it shows the need of any day: `--date D`, `--month`,
                                       #   and it takes `--simulate=-20@2026-10-16`, which just shows the need
book-guard library                     # it lists each book, with `--isbn X` and `--export md`
book-guard backfill-inclusive          # you run it once: it adds 1 page to each session with credit
                                       #   from the time when one end did not count; it takes `--dry-run`
book-guard index                       # it indexes the files that you drop in `Reading/books`
book-guard sync                        # it sends the ledger rows and takes those of the other PCs
```

## The PC can index book files on its own

You can drop a book file in `Reading/books/`.
You can also send it with `Attach book file` in the app.
The photo pass will never index that file, since photos always come first.
The pass just marks it `uploaded` and starts `book-guard-index.service`.
That one shot job runs the `book-guard index` command at low rank.
It takes just spare `CPU` and `IO` time.
`book-guard-index.path` and a spare `book-guard-index.timer` start the job too.
The job reads just whole files.
The embedding step saves its state as it goes.
So a killed run can pick up the book where it stopped.
The PC writes each stage into `state.json` as `index_job`.
The job takes the steps `uploaded/extracting/embedding/done/failed`.
Each step shows the share of parts done.
The PC moves a failed file to `books/failed/`, with its cause in `<file>.txt`.
The app's `Retry` puts it back in the queue.

## The app does it all on the phone and the PC

The Flutter app in `app/` does all of it.
The `Status` tab shows the pace.
A tap on a session shows its photos.
It also shows the text that the PC read off them.
It also shows your summary and what the grader said.
The `Read` tab holds the photo buttons, which wait for the PC's word.
It also holds the summary and a grid of each photo.
The `Book` tab finds books through search in `Open Library` and `Biblioteka Narodowa`.
It also takes an `ISBN` that you type, and its `Edit` form has `Fill from ISBN`.
A photo of the contents page gives the book its list of parts.
The `Book` tab also links a book file.
It shows how far the index job got.
The `Library` tab lists each book with its sessions and whole summaries.
It also shows what the grader said and your notes.
The `Status` tab also shows this week's list and the month grid.
It shows a day you pick, and a test of `±N` pages.
A `Dart` port of the plan does the math offline.

The phone runs the built `APK`, which signs in to `dufs` as `bookguard`.
On the PC, `book-guard-desktop` serves the web build on `localhost:8773`.
It shows that build in a `Chrome` `--app` window.
It adds the sign in to each `WebDAV` call.
So the browser never holds it.

Both sides write their errors to `Reading/logs/errors.jsonl`.
Each line of that file holds one `JSON` thing.
The bug button in the app makes a copy of the app's own errors.
Then you can paste them.
You can send a failed photo again with its page tag.
You can also flag it with "this should not fail".
That note holds the photo, both reads, and the real page.
The PC files that note in `~/.local/share/book_guard/reports/`.
From there, the note can make a new row of tagged photos for `scripts/page_truth.py`.
`~/data/book-guard_binaries/page_truth/` holds that set.

In a Claude session, `/book-check` sends a summary to the same grader.
A hook gates it to `Haiku`, and `keep model` lifts that gate.
The `book-guard` MCP server reads data but never writes it.
It gives `get_status`, `search_book`, and `session_text`.

## The app sends its errors to a shared queue

The shared `app-errors` queue gets each error that no code caught.
It gets each thread error and each `Tk` call back error.
It also gets each freeze of a lock window that lasts past 1 second.
`gatelock.error_report` sends them there, through `book_guard/_error_report.py`.
The CLI installs that hook.
The `app-errors` job on the PC turns each one into a task card.
The `todoImplementer` board gets that card.
The `kuhyx/utils` repo tells more in `DOCS-app-errors.md`.
The screen shows nothing of it.

## These commands install the tool

```bash
./install.sh                 # it installs the package, the file tools, and the user jobs for `systemd`
scripts/setup_mcp.sh         # it builds the MCP `venv` and lists the server in your user scope
~/src/dufs-cloud/scripts/add_dufs_login.sh bookguard /Reading rw
```
