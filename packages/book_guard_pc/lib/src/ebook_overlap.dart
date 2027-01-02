/// How reads in the app and reads on paper share the clock.
///
/// Nobody reads both at once, so one hour never counts twice: a read in the
/// app over a paper session is refused when it arrives, and a paper session
/// that is made later over a read in the app does not count.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/session_pairing.dart';

/// From when to when.
typedef Span = ({Moment start, Moment end});

/// Whether [one] and [other] share a moment; ends that touch do not.
bool overlaps(Span one, Span other) =>
    one.start < other.end && other.start < one.end;

/// From the first photo of [session] to the last.
Span spanOf(Session session) =>
    (start: session.start.taken, end: session.end.taken);

/// The times that close an open paper start: each start in the app, and each
/// change of the book. Every caller of [buildSessions] takes them from here.
List<Moment> sessionBreaks(Iterable<Moment> starts, Ledger ledger) => [
  ...starts,
  ...ledger.switchTimes,
];

/// Whether [session] is on paper, in hours that were read in the app.
bool clashes(Session session, List<Session> app) =>
    session.ebook == null &&
    app.any((read) => overlaps(spanOf(session), spanOf(read)));

/// The book that [session] read; a read in the app names its own.
Book? bookOf(Ledger ledger, Session session) {
  final read = session.ebook;
  if (read == null) return ledger.bookAt(session.end.taken);
  final books = ledger.books.where((book) => book.isbn == read.isbn);
  return books
          .where((book) => !(book.registeredAt > session.end.taken))
          .lastOrNull ??
      books.lastOrNull;
}

/// Finds the paper in the way of a read in the app.
extension PaperConflict on BookHome {
  /// The paper session that can count and that [span] lies over, if any.
  ///
  /// [starts] are those of the reads that are stored. A session that was only
  /// leafed through never counts, so it is in nobody's way.
  Session? paperConflict(Span span, List<Moment> starts) {
    final rows = ledger.load();
    return buildSessions(
          pagesOf(rows, loadPhotos()),
          sessionBreaks(starts, rows),
        )
        .where(
          (session) =>
              session.state != SessionState.tooFast &&
              overlaps(span, spanOf(session)),
        )
        .firstOrNull;
  }
}
