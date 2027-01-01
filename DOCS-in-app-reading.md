# The PC counts the pages that you read in the app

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
Then the app sends the session to the PC as an `ebook_session` request.
It also sends it when you leave the app or the screen goes dark.
The app counts the pages above the first line on the screen.
On the last screen of the book, it counts the last page too.
The app starts the next session when you come back.
The session counts plain wall clock time from start to end.
The app takes up a killed session for up to 6 hours.
The phone drops the session if you read less than one page.
It also drops it past 6 hours, or at less than 35 seconds a page.
If you just leave the app, the phone keeps a short session for 10 minutes.
The app does not count the time in between.

The PC counts the pages once more with its own copy of the map.
It stores the session in `ebook_sessions.json`, and it only adds to that file.
You write no summary for it.
The PC knows what text the screen showed, and when.
So the PC gives credit at once, at 35 seconds a page or more.
The PC joins two reads with a gap of 10 minutes or less.
The two reads must share a page.
The PC does not count the gap as read time.
The app shows its pages as `≈ p.` in each place.
Its ledger row has `detail.source == "ebook"` and `detail.estimated == "1"`.
It also has `detail.grader == "reading"`.
It can't share time with a paper session.
The PC drops a paper session that spans it later.
