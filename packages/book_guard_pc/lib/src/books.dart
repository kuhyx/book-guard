/// The registered books. The newest `book` row is the one being read.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// One line of the contents: where a chapter starts, and its title.
typedef Chapter = ({int start, String title});

/// A book as it was registered.
class Book {
  /// Creates it.
  const new({
    required this.isbn,
    required this.title,
    required this.author,
    required this.pages,
    required this.registeredAt,
    this.chapters = const [],
  });

  /// Its number.
  final String isbn;

  /// Its title.
  final String title;

  /// Who wrote it; can be empty.
  final String author;

  /// The last page that counts, if known.
  final int? pages;

  /// When it was registered.
  final Moment registeredAt;

  /// The contents, by page.
  final List<Chapter> chapters;

  /// The chapter with [page], and its number from 1 on.
  (int, Chapter)? chapterAt(int page) {
    final at = chapters.lastIndexWhere((chapter) => chapter.start <= page);
    return at < 0 ? null : (at + 1, chapters[at]);
  }

  /// Title and author, for a person.
  String get label => author.isEmpty ? title : '$title -- $author';
}

/// The good `[start, title]` rows, by page; the last one wins for a page.
List<Chapter> normaliseChapters(Object? rows) {
  final byStart = <int, String>{};
  for (final row in rows is List ? rows : const <Object?>[]) {
    if (row case [final int start, final title] when start > 0) {
      final text = pythonStrip(pythonStrOf(title));
      if (text.isNotEmpty) byStart[start] = text;
    }
  }
  return [
    for (final start in byStart.keys.toList()..sort())
      (start: start, title: byStart[start]!),
  ];
}

/// The books in a ledger.
extension Books on Ledger {
  /// Every registration, oldest first. A book that was registered again has
  /// two; the newer one counts.
  List<Book> get books => [for (final row in ofKind(Kind.book)) _bookOf(row)];

  /// The book being read at [moment]. Before the first registration it is the
  /// first book, so pages that were photographed before the barcode count.
  Book? bookAt(Moment moment) {
    final all = books;
    return all.where((book) => !(book.registeredAt > moment)).lastOrNull ??
        all.firstOrNull;
  }

  /// When the reader changed the book: no paper session goes over one.
  List<Moment> get switchTimes => [
    for (final row in ofKind(Kind.book))
      if (row.detail[_switched] == '1') Moment.parse(row.createdAt),
  ];
}

/// Writes books into the ledger.
extension RegisterBooks on BookHome {
  /// Makes a book the one being read, as a new row.
  ///
  /// Without [chapters] the book keeps those it has, if it is the same one: a
  /// row that only corrects the page count must not lose them.
  Book register({
    required String isbn,
    required String title,
    String author = '',
    int? pages,
    List<Chapter>? chapters,
  }) {
    if (isbn.isEmpty) {
      throw ArgumentError('a book needs an ISBN to be registered');
    }
    final now = Moment.utc(clock());
    final current = ledger.load().bookAt(now);
    final contents =
        chapters ?? (current?.isbn == isbn ? current!.chapters : const []);
    return _append(now, isbn, {
      'isbn': isbn,
      'title': title,
      'author': author,
      'pages': pages == null || pages == 0 ? '' : '$pages',
      'chapters': contents.isEmpty
          ? ''
          : pythonJsonEncode([
              for (final (:start, :title) in contents) [start, title],
            ], ascii: false),
    });
  }

  /// Makes the registered book [isbn] the one being read, from [at] on: the
  /// tap in the app, which can arrive late. It is never after now, and always
  /// after the newest book row, so the rows stay in the order of time.
  ///
  /// The caller holds the write lock. Throws a [StateError] for a book that
  /// was never registered.
  Book switchBook(String isbn, {Moment? at}) {
    final rows = ledger.load().ofKind(Kind.book);
    final mine = rows.where((row) => row.detail['isbn'] == isbn).lastOrNull;
    if (mine == null) {
      throw StateError('ISBN $isbn is not registered; add it first');
    }
    final newest = _bookOf(rows.last);
    if (newest.isbn == isbn) return newest;
    final now = Moment.utc(clock());
    final floor = Moment(
      newest.registeredAt.at.add(const Duration(microseconds: 1)),
      newest.registeredAt.offset,
    );
    final tap = at != null && at < now ? at : now;
    return _append(floor > tap ? floor : tap, isbn, {
      ...mine.detail,
      _switched: '1',
    });
  }

  Book _append(Moment at, String isbn, Map<String, String> detail) {
    final row = Entry(
      id: 'book:$isbn:$at',
      kind: Kind.book,
      day: isoDay(at.localDay),
      detail: detail,
      createdAt: '$at',
    );
    ledger.append(row);
    return _bookOf(row);
  }
}

const _switched = 'switched';

final _digits = RegExp(r'^[0-9]+$');

/// A number of a row's detail, which is all text; null if it is none.
int? countOf(Map<String, String> detail, String name) {
  final text = detail[name] ?? '';
  return _digits.hasMatch(text) ? int.parse(text) : null;
}

Book _bookOf(Entry row) => Book(
  isbn: row.detail['isbn'] ?? '',
  title: row.detail['title'] ?? '',
  author: row.detail['author'] ?? '',
  pages: countOf(row.detail, 'pages'),
  registeredAt: Moment.parse(row.createdAt),
  chapters: _chaptersOf(row.detail['chapters'] ?? ''),
);

List<Chapter> _chaptersOf(String text) {
  if (text.isEmpty) return const [];
  try {
    return normaliseChapters(pythonJsonDecode(text));
  } on FormatException {
    // A book with a broken list of contents is still that book.
    return const [];
  }
}
