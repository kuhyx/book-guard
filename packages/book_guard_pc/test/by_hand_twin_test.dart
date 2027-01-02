/// A session credited by hand, and the pages added to old credits: the same
/// in Dart and in Python.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/by_hand.dart';
import 'package:book_guard_pc/src/corrections.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session_pairing.dart';
import 'package:test/test.dart';

import 'steps.dart';

const _isbn = '9788328395084';

String _sha(int at) => '$at'.padRight(64, 'a');

void main() {
  test('accept and backfill write the same rows', () async {
    final both = Steps()..now = DateTime.utc(2026, 12, 11, 7);
    final Steps(:home, :pools) = both;
    final old = 'session:${'a' * 16}-${'b' * 16}';
    for (final (id, detail) in <(String, Map<String, String>)>[
      (old, {'isbn': _isbn, 'title': 'T', 'ended_at': '2026-11-01T10:00:00Z'}),
      ('$old#2', const {}),
      ('session:${'c' * 16}-${'d' * 16}', {'counting': 'inclusive'}),
      ('session:ebook-${'e' * 16}', const {}),
      ('bonus:$old', const {}),
      ('inclusive:$old#2', const {}),
    ]) {
      home.ledger.append(
        Entry(
          id: id,
          kind: Kind.credit,
          day: '2026-11-01',
          amount: 5,
          detail: detail,
        ),
      );
    }
    both.put(
      'data/ledger.json',
      jsonDecode(File('${both.ours}/data/ledger.json').readAsStringSync())
          as Object,
    );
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
    // Two sessions: 5 pages in 30 min, and 20 pages in 4 min.
    both
      ..put('data/photos.json', {
        for (final (at, (page, minute)) in const [
          (10, 0),
          (14, 30),
          (15, 40),
          (34, 44),
        ].indexed)
          _sha(at): PhotoRecord(
            sha: _sha(at),
            name: 'p$at.jpg',
            takenAt: DateTime.utc(2026, 12, 11, 8, minute).toIso8601String(),
            uploadedAt: DateTime.utc(2026, 12, 11, 9).toIso8601String(),
            kind: PhotoWord.page,
            page: page,
            text: 'words ' * 40,
          ).toRow(),
      })
      ..now = DateTime.utc(2026, 12, 11, 10);
    final sessions = buildSessions(usablePages(home.loadPhotos()));
    expect(sessions, hasLength(2));
    final [slow, fast] = [for (final one in sessions) one.id];

    Future<void> accept(String id, String reason, {bool floor = false}) =>
        both.step(
          'accept',
          {'session': id, 'reason': reason, 'floor': floor},
          () async {
            try {
              final row = await home.accept(
                id,
                reason,
                pools,
                ignoreFloor: floor,
              );
              return [row.id];
            } on Refused catch (error) {
              return error.message;
            }
          },
        );
    await accept('session:none', 'why');
    await accept(slow, '  ');
    await accept(fast, 'why');
    await accept(slow, ' the grader was wrong ', floor: true);
    await accept(slow, 'again');
    await accept(fast, 'the phone lost a photo', floor: true);
    for (final dry in [true, false, false]) {
      await both.step('backfill', {'dry': dry}, () async {
        return [
          for (final row in await home.backfillInclusive(dryRun: dry)) row.id,
        ];
      });
    }
    final said = await both.compare(['data/ledger.json', 'Reading/NEXT.txt']);
    expect(said[4], [isA<String>()], reason: 'the slow one has its credit');
    expect(said[5], 'This session was already credited.');
    expect(said[6], [isA<String>()], reason: 'the fast one has it too');
    expect(said.skip(7), [
      ['inclusive:$old'],
      ['inclusive:$old'],
      <Object>[],
    ]);
  });
}
