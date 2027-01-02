/// One stretch of reading: two photos, or a read in the app.
library;

import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';

/// Where a session is before any verdict. Old apps know `needs-check-photo`
/// as well; no session gets it now.
abstract final class SessionState {
  /// Read faster than a person reads.
  static const tooFast = 'too-fast';

  /// It waits for its summary.
  static const needsQuiz = 'needs-quiz';
}

/// What was read in the app: the text of an ebook from one place to another.
class EbookSpan {
  /// Creates it.
  const new({
    required this.key,
    required this.isbn,
    required this.startOffset,
    required this.endOffset,
    this.later = const [],
    this.pauses = 0,
    this.lastPage,
  });

  /// The app's name for the session.
  final String key;

  /// The book.
  final String isbn;

  /// Where the reading began.
  final int startOffset;

  /// Where it ended.
  final int endOffset;

  /// The names of the reads that were joined to this one.
  final List<String> later;

  /// The seconds between them, when the book was shut.
  final double pauses;

  /// The last page of the copy, if known.
  final int? lastPage;
}

/// A start and a stop, and the check photo of an old session.
class Session {
  /// Creates it.
  new(this.start, this.end, this.checkPage, {this.ebook});

  /// The photo at the start. For a read in the app it stands for the tap on
  /// Start, and its page is an estimate.
  final PhotoRecord start;

  /// The photo at the stop.
  final PhotoRecord end;

  /// The page that the check photo had to show.
  final int? checkPage;

  /// The read in the app, if it is one.
  final EbookSpan? ebook;

  /// The check photo.
  PhotoRecord? check;

  /// A later start that the reader set.
  Moment? started;

  /// An earlier stop that the reader set.
  Moment? ended;

  /// When the reading began.
  Moment get startedAt => started ?? start.taken;

  /// When it ended.
  Moment get endedAt => ended ?? end.taken;

  /// Its name in the ledger.
  String get id => switch (ebook) {
    final read? => 'session:ebook-${read.key}',
    null => 'session:${_short(start.sha)}-${_short(end.sha)}',
  };

  /// The names its credit is under: one for each read that was joined.
  List<String> get ledgerIds => [
    id,
    for (final key in ebook?.later ?? const <String>[]) 'session:ebook-$key',
  ];

  /// The pages read. Both ends of a paper session count; in the app the end is
  /// the first page that was not read.
  int get pages => (end.page ?? 0) - (start.page ?? 0) + (estimated ? 0 : 1);

  /// The last page to show: never one after the end of the book.
  int? get shownEnd {
    final (page, last) = (end.page, ebook?.lastPage ?? 0);
    return page != null && last != 0 && last < page ? last : page;
  }

  /// The time read, without the pauses.
  double get seconds =>
      (endedAt - startedAt).inMicroseconds / 1000000 - (ebook?.pauses ?? 0);

  /// The whole minutes read.
  int get minutes => (seconds / 60).floor();

  /// One of [SessionState].
  String get state => seconds < pages * minSecondsPerPage
      ? SessionState.tooFast
      : SessionState.needsQuiz;

  /// Whether its pages are an estimate, as it was read in the app.
  bool get estimated => ebook != null;

  /// The photos whose text the grader sees. A start by hand shows none.
  List<PhotoRecord> get evidence => [
    if (!estimated)
      for (final photo in [start, ?check, end])
        if (photo.name != PhotoWord.manualStart) photo,
  ];
}

String _short(String sha) => sha.length < 16 ? sha : sha.substring(0, 16);
