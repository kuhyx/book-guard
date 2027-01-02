/// The verdict on a session, and the row that it gets in the ledger.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/bonus.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:python_compat/python_compat.dart';

/// The grader of a read in the app: its own times, as no summary was asked.
const readingGrader = 'reading';

/// What the grader said.
class Verdict {
  /// Creates it.
  const new({
    required this.passed,
    this.feedback = '',
    this.missing = const [],
    this.ungraded = false,
    this.grader = '',
    this.votes = const [],
    this.floorWaived = false,
  });

  /// Whether the session counts.
  final bool passed;

  /// What the reader is told.
  final String feedback;

  /// If it failed: the topics to add.
  final List<String> missing;

  /// Whether it counts only because no grader answered in time.
  final bool ungraded;

  /// Who judged: `claude:<model>`, `local:<model>` or [readingGrader].
  final String grader;

  /// What each call said, in order.
  final List<bool> votes;

  /// Whether the owner let a session count that was too fast.
  final bool floorWaived;

  /// The same by another [grader], with all the [votes].
  Verdict by(String grader, List<bool> votes) => Verdict(
    passed: passed,
    feedback: feedback,
    missing: missing,
    ungraded: ungraded,
    grader: grader,
    votes: votes,
    floorWaived: floorWaived,
  );
}

/// Whether one of [verdicts] is a credit: that ends the grading for good.
bool credited(List<Entry>? verdicts) =>
    verdicts?.any((row) => row.kind == Kind.credit) ?? false;

/// The first [count] signs of [text], as Python counts them.
String cut(String text, int count) =>
    text.length <= count ? text : String.fromCharCodes(text.runes.take(count));

/// Writes verdicts.
extension Verdicts on BookHome {
  /// Writes the credit or the reject for [session], and gives the row back.
  ///
  /// The first one has the name of the session, the next `#2`, `#3` and so on.
  /// Null, and no row, if the session has its credit already: two summaries
  /// that are graded side by side must not both count. The caller holds the
  /// write lock.
  ///
  /// The day is the one on which the reading ended, so the hour belongs to
  /// that evening, even if the summary comes the next morning.
  Future<Entry?> recordVerdict(
    Book? book,
    Session session,
    Verdict verdict,
    String summary,
    DayPools pools,
  ) async {
    final rows = ledger.load();
    final earlier = rows.verdicts()[session.id] ?? const [];
    if (credited(earlier)) return null;
    final attempt = earlier.length + 1;
    final day = session.endedAt.localDay;
    Entry row(Map<String, String> detail) => Entry(
      id: attempt > 1 ? '${session.id}#$attempt' : session.id,
      kind: verdict.passed ? Kind.credit : Kind.reject,
      day: isoDay(day),
      amount: verdict.passed ? session.pages : 0,
      detail: detail,
    );
    final detail = _detail(book, session, verdict, summary, attempt);
    final earned = verdict.passed && await rows.earns(row(detail), pools);
    final entry = row({...detail, if (earned) 'bonus': '1'});
    ledger.append(entry);
    // The credit is on disk by now: a failure here costs nothing of it.
    if (entry.amount > 0) await recordProgress(day, pools);
    return entry;
  }
}

Map<String, String> _detail(
  Book? book,
  Session session,
  Verdict verdict,
  String summary,
  int attempt,
) {
  final typed = [
    for (final (role, photo) in [
      ('start', session.start),
      ('end', session.end),
      ('check', session.check),
    ])
      if (photo?.pageSource == PhotoWord.typed) role,
  ];
  final check = session.checkPage ?? 0;
  return {
    'isbn': book?.isbn ?? '',
    'title': book?.title ?? '',
    'start_page': '${session.start.page}',
    'end_page': '${session.shownEnd}',
    'check_page': check == 0 ? '' : '$check',
    'pages': '${session.pages}',
    'minutes': '${session.minutes}',
    'started_at': '${session.startedAt.epochSeconds}',
    'ended_at': '${session.endedAt.epochSeconds}',
    'bonus': '0',
    'counting': 'inclusive',
    'feedback': cut(verdict.feedback, 1500),
    'summary': cut(pythonStrip(summary), 1000),
    'attempt': '$attempt',
    'missing': verdict.missing.join('\n'),
    'graded': verdict.ungraded ? '0' : '1',
    'grader': verdict.grader,
    // `book-guard start` opened it: no photo shows the start.
    if (session.start.name == PhotoWord.manualStart) 'start': 'manual',
    if (typed.isNotEmpty) ...{
      'page_source': PhotoWord.typed,
      'typed_photos': typed.join(','),
    },
    if (session.ebook case final read?) ...{
      'source': 'ebook',
      'estimated': '1',
      'start_offset': '${read.startOffset}',
      'end_offset': '${read.endOffset}',
    },
    if (verdict.floorWaived) 'floor': 'waived',
  };
}
