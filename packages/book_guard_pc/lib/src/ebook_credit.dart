/// Reading in the app proves itself: it is joined and credited with no summary.
///
/// A book that was shut and opened again soon is one session. Only what is
/// shown is joined: each read keeps a row of its own in the ledger.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/ebook_overlap.dart';
import 'package:book_guard_pc/src/ebook_reads.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/write_lock.dart';

/// The longest break inside one session; the app has the same.
const joinGap = Duration(minutes: 10);

/// The reads in the app, each run with short breaks as one session.
List<Session> joined(List<Session> app) {
  final found = <Session>[];
  for (final read in _byStart(app)) {
    final whole = found.isEmpty ? null : _join(found.last, read);
    if (whole != null) found.removeLast();
    found.add(whole ?? read);
  }
  return found;
}

// Dart's sort does not keep the order of equals; Python's does.
List<Session> _byStart(List<Session> app) {
  final order = app.indexed.toList()
    ..sort((one, other) {
      final byTime = one.$2.start.taken.compareTo(other.$2.start.taken);
      return byTime != 0 ? byTime : one.$1.compareTo(other.$1);
    });
  return [for (final (_, read) in order) read];
}

// Joined only while the whole keeps the pace: pages that were leafed through
// stay alone, and never take the reading before them along.
Session? _join(Session first, Session then) {
  final (a, b) = (first.ebook, then.ebook);
  final gap = then.start.taken - first.end.taken;
  if (a == null ||
      b == null ||
      a.isbn != b.isbn ||
      first.end.page != then.start.page ||
      gap > joinGap) {
    return null;
  }
  final whole = Session(
    first.start,
    then.end,
    null,
    ebook: EbookSpan(
      key: a.key,
      isbn: a.isbn,
      startOffset: a.startOffset,
      endOffset: b.endOffset,
      later: [...a.later, b.key],
      pauses: a.pauses + gap.inMicroseconds / 1000000,
      lastPage: b.lastPage,
    ),
  );
  return whole.state == SessionState.tooFast ? null : whole;
}

/// Credits the reads.
extension CreditReads on BookHome {
  /// Credits every read that has no credit yet, and gives the new rows back.
  /// One that was leafed through gets none.
  Future<List<Entry>> creditReads(DayPools pools) =>
      exclusive(dataFolder, () async {
        final reads = {for (final read in appSessions()) read.id: read};
        final rows = ledger.load();
        final verdicts = rows.verdicts();
        return [
          for (final session in joined([...reads.values]))
            if (session.state != SessionState.tooFast)
              for (final id in session.ledgerIds)
                if (!credited(verdicts[id]))
                  ?await recordVerdict(
                    bookOf(rows, reads[id]!),
                    reads[id]!,
                    const Verdict(
                      passed: true,
                      ungraded: true,
                      grader: readingGrader,
                    ),
                    '',
                    pools,
                  ),
        ];
      });
}
