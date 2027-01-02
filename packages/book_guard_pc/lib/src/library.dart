/// Every book that was ever read: its sessions, all summaries with the answers
/// of the grader, and the notes.
///
/// From the ledger, whose rows have the book, the pages and the times, so a
/// session whose photos are gone still shows; from the state, for the sessions
/// with no verdict yet; and from the two files that are not signed.
///
/// A book is finished when a credited session ended on its last page, whenever
/// that was.
library;

import 'dart:math';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/notes.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/session_files.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/stable_sort.dart';
import 'package:book_guard_pc/src/summaries.dart';
import 'package:book_guard_pc/src/verdict.dart';

/// How far a book is.
enum BookStatus {
  /// Its last page was read.
  finished('finished', 'finished'),

  /// It has a session.
  reading('reading', 'in progress'),

  /// It has none.
  unread('not-started', 'not started');

  new(this.word, this.label);

  /// The word in the file.
  final String word;

  /// The same for a person.
  final String label;
}

/// One verdict on a summary.
class Attempt {
  /// Creates it.
  const new(this._row, this.summary);

  final Entry _row;

  /// The summary in full.
  final String summary;

  /// Its name.
  String get id => _row.id;

  /// Whether the summary passed.
  bool get passed => _row.kind == Kind.credit;

  /// What the grader said.
  String get feedback => _row.detail['feedback'] ?? '';

  /// Who graded it; empty in old rows.
  String get grader => _row.detail['grader'] ?? '';

  /// Whether a grader saw it at all.
  bool get graded => _row.detail['graded'] != '0';

  /// As the app reads it.
  Map<String, Object?> toRow() => {
    'id': id,
    'passed': passed,
    'summary': summary,
    'feedback': feedback,
    'missing': [
      for (final topic in (_row.detail['missing'] ?? '').split('\n'))
        if (topic.isNotEmpty) topic,
    ],
    'grader': grader,
    'graded': graded,
    'at': _row.createdAt,
  };
}

/// A session with every attempt at its summary.
class LibrarySession {
  const new _({
    required this.id,
    required this.isbn,
    required this.status,
    required this.credited,
    required this.attempts,
    required this._numbers,
    required this._photos,
  });

  /// Its name in the ledger.
  final String id;

  /// The book.
  final String isbn;

  /// A word of [SessionState] or [ViewStatus], or `failed-quiz`.
  final String status;

  /// Whether its pages count.
  final bool credited;

  /// The verdicts, oldest first. A read in the app has none: it was credited
  /// as it was read.
  final List<Attempt> attempts;

  final Map<String, Object?> _numbers;
  final List<Map<String, Object?>> _photos;

  /// The first page.
  int? get startPage => _numbers['start_page'] as int?;

  /// The last one.
  int? get endPage => _numbers['end_page'] as int?;

  /// How many.
  int? get pages => _numbers['pages'] as int?;

  /// How long.
  int? get minutes => _numbers['minutes'] as int?;

  /// When it began; empty if the row does not say.
  String get startedAt => _numbers['started_at']! as String;

  /// When it ended; empty if the row does not say.
  String get endedAt => _numbers['ended_at']! as String;

  /// Whether the pages are an estimate.
  bool get estimated => _numbers['estimated']! as bool;

  /// As the app reads it.
  Map<String, Object?> toRow() => {
    'id': id,
    'isbn': isbn,
    ..._numbers,
    'status': status,
    'credited': credited,
    'attempts': [for (final attempt in attempts) attempt.toRow()],
    'photos': _photos,
  };
}

/// A book with all that belongs to it.
class LibraryBook {
  /// Creates it.
  const new(
    this.book, {
    required this.registeredAt,
    required this.sessions,
    required this.notes,
    required this.current,
  });

  /// The book, as it was registered last.
  final Book book;

  /// When it was registered first.
  final Moment registeredAt;

  /// Its sessions, in the order in which they ended.
  final List<LibrarySession> sessions;

  /// Its notes, by page.
  final List<Note> notes;

  /// Whether it is the one being read.
  final bool current;

  Iterable<LibrarySession> get _done => sessions.where((one) => one.credited);

  /// When its last page was read.
  String? get finishedAt {
    final last = book.pages ?? 0;
    if (last == 0) return null;
    return _done
        .where((one) => (one.endPage ?? 0) >= last)
        .firstOrNull
        ?.endedAt;
  }

  /// How far it is.
  BookStatus get status => (finishedAt ?? '').isNotEmpty
      ? BookStatus.finished
      : sessions.isEmpty
      ? BookStatus.unread
      : BookStatus.reading;

  /// All pages that count.
  int get pagesRead => _done.fold(0, (sum, one) => sum + (one.pages ?? 0));

  /// The furthest page that counts; 0 if there is none.
  int get lastPageRead => _done.fold(0, (at, one) => max(at, one.endPage ?? 0));

  /// When the first session began.
  String? get firstReadAt => sessions.firstOrNull?.startedAt;

  /// When the last one ended.
  String? get lastReadAt => sessions.lastOrNull?.endedAt;

  /// As the app reads it.
  Map<String, Object?> toRow() => {
    'isbn': book.isbn,
    'title': book.title,
    'author': book.author,
    'pages': book.pages,
    'chapters': [
      for (final (:start, :title) in book.chapters)
        {'start': start, 'title': title},
    ],
    'registered_at': '$registeredAt',
    'current': current,
    'status': status.word,
    'finished_at': finishedAt,
    'pages_read': pagesRead,
    'last_page_read': lastPageRead == 0 ? null : lastPageRead,
    'first_read_at': firstReadAt,
    'last_read_at': lastReadAt,
    'sessions': [for (final session in sessions) session.toRow()],
    'notes': notes,
  };
}

/// The library as the app reads it.
Map<String, Object?> libraryRow(List<LibraryBook> books) => {
  'schema': 1,
  'books': [for (final book in books) book.toRow()],
};

/// Makes the library.
extension Library on BookHome {
  /// The books: the one being read, then the others, last read first.
  List<LibraryBook> libraryBooks(Snapshot snap) {
    final rows = ledger.load();
    final (newest, first) = (<String, Book>{}, <String, Moment>{});
    for (final book in rows.books) {
      newest[book.isbn] = book;
      first.putIfAbsent(book.isbn, () => book.registeredAt);
    }
    final notes = _notesOrNone();
    final sessions = _librarySessions(rows, snap);
    final books = [
      for (final MapEntry(key: isbn, value: book) in newest.entries)
        LibraryBook(
          book,
          registeredAt: first[isbn]!,
          sessions: [
            for (final one in sessions)
              if (one.isbn == isbn) one,
          ],
          notes: notesOf(notes, isbn),
          current: isbn == snap.book?.isbn,
        ),
    ];
    String when(LibraryBook one) {
      final last = one.lastReadAt ?? '';
      return last.isEmpty ? '${one.registeredAt}' : last;
    }

    return [
      ...books.where((one) => one.current),
      ...stableSorted(
        books.where((one) => !one.current),
        (one, other) => when(other).compareTo(when(one)),
      ),
    ];
  }

  /// Writes the library for the app if it changed; a failure is only logged.
  void writeLibrary(Snapshot snap) {
    try {
      writeIfChanged(library, libraryRow(libraryBooks(snap)));
    } on Exception catch (error) {
      warn('could not write ${library.path}: $error');
    }
  }

  Map<String, Note> _notesOrNone() {
    try {
      return loadNotes();
    } on FormatException catch (error) {
      warn('notes unreadable ($error); the library shows none');
      return {};
    }
  }

  List<LibrarySession> _librarySessions(Ledger rows, Snapshot snap) {
    final full = loadSummaries();
    final views = {for (final view in snap.sessions) view.session.id: view};
    // A joined session has a row for each read: it is one entry here.
    final whole = {
      for (final MapEntry(key: id, value: view) in views.entries)
        for (final part in view.session.ledgerIds) part: id,
    };
    final verdicts = <String, List<Entry>>{};
    for (final MapEntry(key: id, value: found) in rows.verdicts().entries) {
      if (!id.startsWith('session:')) continue;
      verdicts.putIfAbsent(whole[id] ?? id, () => []).addAll(found);
    }
    return stableSorted([
      for (final id in {...verdicts.keys, ...views.keys})
        _librarySession(id, verdicts[id] ?? const [], views[id], full),
    ], (one, other) => one.endedAt.compareTo(other.endedAt));
  }
}

LibrarySession _librarySession(
  String id,
  List<Entry> rows,
  SessionView? view,
  Map<String, String> full,
) {
  final detail = rows.lastOrNull?.detail ?? const <String, String>{};
  final credited = rows.any((row) => row.kind == Kind.credit);
  final isbn = detail['isbn'] ?? '';
  return LibrarySession._(
    id: id,
    isbn: isbn.isEmpty ? view?.book?.isbn ?? '' : isbn,
    status: view?.status ?? (credited ? ViewStatus.credited : 'failed-quiz'),
    credited: credited,
    attempts: [
      for (final row in rows)
        if (row.detail['grader'] != readingGrader)
          Attempt(row, summaryOf(row, full)),
    ],
    numbers: view == null ? _numbersOf(detail) : sessionNumbers(view.session),
    photos: [
      if (view != null)
        for (final (role, photo) in rolesOf(view.session))
          ?photoRef(role, photo),
    ],
  );
}

Map<String, Object?> _numbersOf(Map<String, String> detail) {
  String when(String name) => switch (countOf(detail, name)) {
    null => '',
    final seconds => Moment.local(
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
    ).toString(),
  };
  return {
    for (final name in ['start_page', 'end_page', 'pages', 'minutes'])
      name: countOf(detail, name),
    'started_at': when('started_at'),
    'ended_at': when('ended_at'),
    'source': detail['source'] ?? 'photos',
    'estimated': detail['estimated'] == '1',
  };
}
