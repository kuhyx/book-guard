# These rules set the pace, the lock, and the bonus of `book-guard`

[`README.md`](README.md) shows how `book-guard` works as a whole.

## These rules set the pace

### The month sets a goal

- Each month has a goal of 1000 pages.
- The pool gives `2026-10` 849 pages, `2026-11` 821, and `2026-12` 849.
- Each goal also takes its share of the year's balance.
- The PC splits the goal by weight on the days that are not free.
- `Tue` to `Thu` get 15 each, `Mon` and `Fri` get 30, and `Sat` and `Sun` get 50.
- The PC sets these weights from 2026-10-12.
- Up to that date, `Tue`-`Thu` and `Fri`-`Mon` split it 20:40.

### A cap holds back `Sat` and `Sun`

- A `Sat` or `Sun` never asks more than 60 pages, debt and all.
- Some months would push `Sat` and `Sun` past that, like February.
- Such a month pins them at 60.
- It spreads the rest on `Mon`-`Fri`, still at 15:30.

### The year keeps a balance

- The balance adds up each month's goal less the pages you read.
- The pool rounds each goal down. The balance takes the 1.5 pages left.
- The PC spreads it in like shares on the months left in the year.
- That spread holds this month too.
- The first months take the odd pages.
- Spare pages cut the goals, and pages you owe raise them.
- The PC never sets a goal less than 0.
- The PC moves December's whole balance to January.

### The PC sets one count of pages for each day

- From 2026-10-18, the PC sets one count of pages a day.
- Each dawn, it takes what the month still needs: goal − pages read − sick days.
- It splits that by those weights on the days left, today too.
- It caps `Sat` and `Sun` the same way.
- The PC rounds today's share up, and that sets today's count.
- That count marks "on pace": it lifts the lock and earns the bonus.
- Nothing moves the count in the day.

### The next dawn takes in what you read

- If you read less, the next dawn's split takes it in.
- The PC spreads what you owe on each later day, by weight.
- `Sat` and `Sun` take their share too, up to 60.
- The year's balance takes what no day can hold.

### Spare pages pay the next days first

- From 2026-12-10, the PC keeps the pages you read past a day's count.
- They pay the next day's count first.
- If they pay all of it, that day asks 0 pages.
- The rest pays the day after that, and so on.
- So one long read clears a few days in a row.
- Each sick day and each free day has a count of 0.
- So the spare pages skip them.
- From January 2027, spare pages from past months pay a month's first days too.
- Up to 2026-12-09, the PC spread spare pages on each later day, by weight.

### These rules set the lock

- `book-guard` locks the PC on a day if the past day missed its count.
- From 11:00 it also locks the PC until you read today's count.
- It locks the PC on no other day.
- A day with a goal of 0 pages keeps its count.
- So a free day and a sick day keep their count.
- Past reads can clear a day, and that day keeps its count too.
- A day with the bonus also keeps its count.
- The days up to 2026-10-17 all keep their count.
- The lock holds the PC from 0:00, from 11:00, or from sign in.
- It holds it until today's count earns its credit.
- A sick day or a free day keeps its count at 11:00 too: no lock.
- The next dawn's split takes a missed count from a sick day.
- You can still use escapes and the treat from `morning_session`.
- An escape used that day skips the 11:00 lock.
- The PC checks the day on wake, once 11:00 has passed.

### Days up to 2026-10-17 kept the old rules

- The pace line used `ceil(target * elapsed / counted)`.
- The line set each day's share due on the next day.
- Spare pages cut `Mon`-`Fri`, and debt fell on `Sat` and `Sun`.
- Today's need summed the base share and a share of the `Sat`/`Sun` debt.
- The PC checked the line at 10:00, 14:00, and 18:00.
- It locked the PC while you trailed the line.
- It held the lock until you caught up or read 20 pages.
- The PC plays those days' counts back as they were.

### A sick day asks no pages

- The PC finds sick days in the shared `sickdays` pool.
- The PC does not treat a sick day as a free day.
- That date must not keep `book`: `sickdays add --keep book` makes it a plain day here.
- The gate takes the whole day off, and the day asks no pages.
- The PC drops its share and does not split it once more.
- The PC cuts the month's goal by that day's *exact* base share.
- Each other day keeps the base share it would have had.
- The year's balance leaves out that share.
- The PC still counts the pages that you read on it.
- If the PC can't read the pool, it finds no sick day.
- Then the gate keeps its rules.

### The PC treats a focus day like a sick day

- `focus_project.stands_down("book", day)` gives true on a focus day.
- Then a live `focus_project` takes the place of your reads.
- `_sick.standing_down` treats that day just like a sick day.
- If the PC can't load `focus_project`, it logs the error.
- Then the gate keeps its old rules.

### The last rules set the terms for escapes, summaries, and sends

- You get 2 escapes a month.
- An escape lets you off for the day, but it adds no pages.
- A failed summary lists the things to add.
- You can write it once more each time that you need.
- The grader checks just those things.
- When Claude goes down, `ollama` grades the summary on this PC.
- With no grader at all for 5 minutes, the PC gives credit with no grade.
- You must send each photo in 7 days of its `EXIF` time.
- The phone keeps each photo in a queue while it is offline.
- These rules took hold on 2026-10-01.

## The evening mode guards the book step of the evening chain

`book-guard lock --production --evening` runs the evening mode.
It runs the book step of the chain of evening gates that `gatelock.evening_chain` drives.
Here the PC checks the read step, and it never checks the pace.
It locks the PC unless the signed ledger holds a `bonus == "1"` credit.
That credit needs a read that stops today.
`earned_time.done_today(READING, ...)` makes that check.
If it can't read the ledger or key, it counts the day as due.
It skips the treat from `morning_session` and the stamp of `night-lockdown` for this night.
It gives `X` 10 seconds at most to start.
With no `X`, it gives exit 3 to mean no window.
It shows the day's pages next to the bonus line.
It also shows a sign to shut down at the edge of the screen.
That sign ends the evening with exit 10.
The window ends its run with exit 0 once the bonus row lands.
It holds rank 150 in the `arbiter`.

## A full day earns a bonus

The tools that use the bonus read it from the ledger.
They fail closed.
A day earns the bonus when its pages reach **today's need**.
The PC sums the pages that got credit from all sessions.
It dates each one by the time the read came to an end.
The bonus gives **+1 hour** of shut down time in `screen-locker`.
It also gives **+1 hour** of games in `steam-backlog-enforcer`.
A day earns it once.
The `credit` row that gets there holds the flag.

A day with a goal of 0 pages earns the bonus with no read.
A free day asks no pages.
A work day that your past reads have cleared asks none too.
The next run of the clock job writes a `bonus:auto:<day>` row of 0 pages, once.
A sick day asks no pages, but it gives no free hour.
Its bonus takes the need of that day as if you were not sick.
`status --json` shows that need as `pace.today_required`.
There, `pace.today_quota` shows 0 and `sick_today` shows true.
The MCP tool `get_status` shows them too.
Up to 2026-10-11, the bonus took one session of 15+ pages and 15+ minutes.
On pace, a session of 10+ pages and 10+ minutes got it.

A late grade can cut the need of a day.
Then that day earns the bonus later.
That day gets a bonus row of 0 pages from `book_guard regrant`.
The PC never edits a signed row.
`book_guard regrant` does no harm when it runs twice, and `--dry-run` shows its plan.
To pay for the bonus, the base shut down time moved to 19:00 on 2026-10-01.
That base has a cap of 23:00.
That date also set the games base to 4 hours, with a cap of 8 hours.
