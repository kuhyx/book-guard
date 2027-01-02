/// Everything that is known at one time: the sessions with their verdicts, the
/// pace, and whether the PC locks.
///
/// The lock window, the command line, the app's state and the MCP server all
/// show this one object, so they cannot differ about what is owed.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/daily_lock.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/ebook_credit.dart';
import 'package:book_guard_pc/src/ebook_overlap.dart';
import 'package:book_guard_pc/src/ebook_reads.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/session_pairing.dart';
import 'package:book_guard_pc/src/session_times.dart';
import 'package:book_guard_pc/src/verdict.dart';

/// What a session can be besides its [SessionState].
abstract final class ViewStatus {
  /// Its pages count.
  static const credited = 'credited';

  /// It is on paper, in hours that were read in the app: it does not count.
  static const overlap = 'overlaps-app-reading';
}

/// A session with its book and its verdicts.
///
/// After a failed summary it still needs one: it is asked for again until one
/// passes.
class SessionView {
  /// Creates it.
  const new(this.session, this.book, this.status, this.verdicts);

  /// The session.
  final Session session;

  /// What was read.
  final Book? book;

  /// A word of [SessionState] or [ViewStatus].
  final String status;

  /// The rows about it, oldest first.
  final List<Entry> verdicts;

  /// The newest verdict of a grader, if there is one.
  Entry? get lastVerdict =>
      verdicts.where((row) => row.detail['grader'] != readingGrader).lastOrNull;
}

/// The state at one time.
class Snapshot {
  const new _({
    required this.today,
    required this.off,
    required this.book,
    required this.sessions,
    required this.openStart,
    required this.pace,
    required this.escapedToday,
    required this.escapesLeft,
    required this.verdict,
    required this.focus,
  });

  /// The day.
  final DateTime today;

  /// The days that ask nothing.
  final DaysOff off;

  /// The book being read.
  final Book? book;

  /// The sessions, in the order in which they ended.
  final List<SessionView> sessions;

  /// The start that waits for its stop.
  final PhotoRecord? openStart;

  /// Where the month stands.
  final Pace pace;

  /// Whether the lock of today was skipped.
  final bool escapedToday;

  /// The escapes left in the month.
  final int escapesLeft;

  /// Whether the PC locks, and why.
  final LockVerdict verdict;

  /// The focus project that takes the place of reading today.
  final String? focus;

  /// Whether today asks nothing, as a sick day or a day of a focus project.
  bool get sickToday => off.sick.contains(today);

  /// The sessions that only miss their summary.
  List<SessionView> get awaitingQuiz => [
    for (final view in sessions)
      if (view.status == SessionState.needsQuiz) view,
  ];
}

/// Reads the state.
extension TakeSnapshot on BookHome {
  /// The state at the time of the clock: rows that were made later do not
  /// count. A broken ledger or photo cache throws.
  Future<Snapshot> snapshot(DayPools pools) async {
    final now = Moment.local(clock());
    final today = now.localDay;
    final off = await pools.around(today);
    final rows = ledger.load().asOf(now.at, warn: warn);
    final photos = loadPhotos();
    final app = appSessions();
    final breaks = sessionBreaks([
      for (final read in app) read.start.taken,
    ], rows);
    final pages = pagesOf(rows, photos);
    final pace = rows.pace(today, off);
    final escapes = rows._escapesIn(today);
    final escaped = escapes.any((row) => row.day == isoDay(today));
    final here = now.at.toLocal();
    final verdict = dailyLock(
      pace,
      keptYesterday: rows.pace(addDays(today, -1), off).kept,
      sick: off.sick.contains(today),
      free: off.isFree(today),
      escaped: escaped,
      afterSlot: Duration(hours: here.hour, minutes: here.minute) >= lockSlot,
    );
    final focus = await pools.focusName(today);
    final left = escapesPerMonth - escapes.length;
    return Snapshot._(
      today: today,
      off: off,
      book: rows.bookAt(now),
      sessions: _views(rows, buildSessions(pages, breaks), app),
      openStart: openStart(pages, breaks),
      pace: pace,
      escapedToday: escaped,
      escapesLeft: left < 0 ? 0 : left,
      focus: focus,
      verdict: focus == null
          ? verdict
          : (locked: verdict.locked, reason: 'focus day: $focus'),
    );
  }

  List<SessionView> _views(
    Ledger rows,
    List<Session> paper,
    List<Session> app,
  ) {
    final verdicts = rows.verdicts();
    final (narrowed, signed) = (loadTimes(), widened(rows));
    final order = [...paper, ...joined(app)].indexed.toList()
      ..sort((one, other) {
        final byEnd = one.$2.end.taken.compareTo(other.$2.end.taken);
        return byEnd != 0 ? byEnd : one.$1.compareTo(other.$1);
      });
    return [
      for (final (_, session) in order)
        _view(
          rows,
          session
            ..narrow(narrowed)
            ..widen(signed),
          app,
          [for (final id in session.ledgerIds) verdicts[id] ?? const []],
        ),
    ];
  }

  SessionView _view(
    Ledger rows,
    Session session,
    List<Session> app,
    List<List<Entry>> parts,
  ) => SessionView(
    session,
    bookOf(rows, session),
    parts.every(credited)
        ? ViewStatus.credited
        : clashes(session, app)
        ? ViewStatus.overlap
        : session.state,
    [...parts.expand((rows) => rows)],
  );
}

extension on Ledger {
  // The escapes of the month of [day] that no later row took back.
  List<Entry> _escapesIn(DateTime day) {
    final undone = {for (final row in ofKind(Kind.escapeUndone)) row.day};
    final month = isoDay(day).substring(0, 7);
    return [
      for (final row in ofKind(Kind.escape))
        if (!undone.contains(row.day) && row.day.startsWith(month)) row,
    ];
  }
}
