/// A book file that is dropped, its page map and what the photos cover: the
/// same in Dart and in Python.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/src/anchor.dart';
import 'package:book_guard_pc/src/book_files.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_files.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session_pairing.dart';
import 'package:test/test.dart';

import 'steps.dart';
import 'words.dart';

const _isbn = '9788328395084';
const _letters = 'aąbcćdeęfghijklłmnńoóprsśtuwyzźż';

String _book(Random random) {
  final words = [
    for (var at = 0; at < 3000; at++)
      [
        for (var left = 2 + random.nextInt(9); left > 0; left--)
          _letters[random.nextInt(_letters.length)],
      ].join(),
  ];
  String paragraph(int size) =>
      [for (var at = 0; at < size; at++) words[random.nextInt(words.length)]]
          .join(at(random));
  return [
    'Tytuł\r\n\r\nAutor 😀',
    for (var left = 0; left < 150; left++) paragraph(5 + random.nextInt(120)),
    'KONIEC.',
    '↑ nota',
  ].join('\n \n\n');
}

/// What is between two words: a blank, two, or the end of a line.
String at(Random random) => const [' ', '  ', '\n'][random.nextInt(3)];

void main() {
  for (var seed = 0; seed < 5; seed++) {
    test('a dropped book gives the same index and page map ($seed)', () async {
      final random = Random(seed);
      final both = Steps()..now = DateTime.utc(2026, 12, 11, 8);
      final Steps(:home) = both;
      final text = _book(random);
      // Each seed is another case: the book, another one, too few photos.
      final shown = seed == 3 ? _book(random) : text;
      final count = seed == 4 ? 2 : 4 + random.nextInt(8);
      final first = {for (var page = 10; page < 40; page++) page}.toList()
        ..shuffle(random);
      final pages = first.take(count).toList()..sort();
      final photos = {
        for (final (at, page) in pages.indexed)
          'sha$at': PhotoRecord(
            sha: 'sha$at',
            name: 'p$at.jpg',
            takenAt: DateTime.utc(2026, 12, 11, 8, 3 * at).toIso8601String(),
            uploadedAt: DateTime.utc(2026, 12, 11, 9).toIso8601String(),
            kind: PhotoWord.page,
            page: page,
            text: shown.substring(
              shown.length * page ~/ 50,
              shown.length * page ~/ 50 + 900,
            ),
          ).toRow(),
      };
      for (final root in [both.ours, both.theirs]) {
        for (final (name, body) in [
          ('book.txt', text),
          ('broken.htmlz', 'not a zip'),
          ('short.md', 'a few words'),
          ('notes.doc', 'no book file'),
        ]) {
          File('$root/Reading/books/$name')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(body);
        }
      }
      await both.step(
        'register',
        {
          'isbn': _isbn,
          'title': 'T',
          'author': 'A',
          'pages': 50,
          'chapters': null,
        },
        () async {
          final made = home.register(
            isbn: _isbn,
            title: 'T',
            author: 'A',
            pages: 50,
          );
          return [made.label, made.pages, made.chapters.length];
        },
      );
      both
        ..put('data/photos.json', photos)
        ..now = DateTime.utc(2026, 12, 11, 10);
      await both.step('index', {}, () async {
        return [
          await home.markWaiting(),
          await home.indexBooks(embed: wordVectors),
        ];
      });
      for (final later in [true, false, false]) {
        await both.step('refresh', {'isbn': _isbn, 'later': later}, () async {
          var asked = 0;
          final made = await home.refreshEbook(
            embed: wordVectors,
            later: later ? () => asked++ : null,
          );
          final file = home.ebookMap(_isbn);
          final json = file.existsSync()
              ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
              : <String, Object?>{};
          return [
            made,
            asked,
            json..remove('inputs'),
            File('${home.ebookMaps}/$_isbn.refused').existsSync(),
          ];
        });
      }
      await both.step('spans', {'isbn': _isbn}, () async {
        final sessions = buildSessions(usablePages(home.loadPhotos()));
        return [
          for (final session in sessions)
            if (await home.findSpan(_isbn, session, embed: wordVectors)
                case final span)
              [span.text, span.reason, span.scores],
        ];
      });
      final said = await both.compare([
        'Reading/books/failed/short.md.txt',
        'Reading/books/done/book.txt',
        if (seed < 3) 'Reading/ebooks/$_isbn.txt',
      ]);
      final refreshed = said[3]! as List<Object?>;
      expect(refreshed[3], seed >= 3, reason: 'the map is refused');
    });
  }
}
