/// A reader with a book of 50 pages and two paper sessions, in both sandboxes.
library;

import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session_pairing.dart';

import 'steps.dart';

/// The ISBN of the book.
const readerIsbn = '9788328395084';

/// The words of [page] of the book.
String pageOf(int page) =>
    [for (var at = 0; at < 120; at++) 'słowo${page * 31 + at * at} strona$page']
        .join(' ');

/// The whole book.
String get readerBook =>
    [for (var page = 1; page <= 50; page++) pageOf(page)].join('\n\n');

/// Registers the book and puts the photos: pages 10-14 in 30 min, and 15-34 in
/// 4 min. Gives the names of the sessions.
Future<List<String>> seedReader(Steps both) async {
  both.now = DateTime.utc(2026, 12, 11, 7);
  await both.step(
    'register',
    {
      'isbn': readerIsbn,
      'title': 'Książka',
      'author': 'Autor',
      'pages': 50,
      'chapters': null,
    },
    () async {
      final made = both.home.register(
        isbn: readerIsbn,
        title: 'Książka',
        author: 'Autor',
        pages: 50,
      );
      return [made.label, made.pages, made.chapters.length];
    },
  );
  both
    ..put('data/photos.json', {
      for (final (at, (page, minute)) in const [
        (10, 0),
        (14, 30),
        (15, 40),
        (34, 44),
      ].indexed)
        '$at'.padRight(64, 'a'): PhotoRecord(
          sha: '$at'.padRight(64, 'a'),
          name: 'p$at.jpg',
          takenAt: DateTime.utc(2026, 12, 11, 8, minute).toIso8601String(),
          uploadedAt: DateTime.utc(2026, 12, 11, 9).toIso8601String(),
          kind: PhotoWord.page,
          page: page,
          text: pageOf(page),
        ).toRow(),
    })
    ..now = DateTime.utc(2026, 12, 11, 10);
  return [
    for (final one in buildSessions(usablePages(both.home.loadPhotos())))
      one.id,
  ];
}
