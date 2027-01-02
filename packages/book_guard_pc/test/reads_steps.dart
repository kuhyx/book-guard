/// Books, reads in the app, verdicts and the hour: the same steps in Dart and
/// in Python leave the same bytes.
///
/// A seed takes 10 s. Tests of one file run one after the other, so the seeds
/// are in files of their own: `reads_twin_*_test.dart`.
library;

import 'dart:math';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/bonus.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_credit.dart';
import 'package:book_guard_pc/src/ebook_reads.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/pictos.dart';
import 'package:book_guard_pc/src/render.dart';
import 'package:book_guard_pc/src/session_pairing.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';

import 'steps.dart';

Map<String, Object?> _map(String isbn) => {
  'schema': 1,
  'knots': [
    [100, 1.5],
    [20000, 20.5],
    [90000, 101.0],
  ],
  'start': 100,
  'end': 90000,
  'last_page': 100,
  'photos': 1,
  'residuals': <double>[],
  'slope': 1000.0,
  'isbn': isbn,
  'text_sha': 'sha-$isbn',
  'chars': 90500,
  'generated_at': '2026-12-01T06:00:00+00:00',
  'inputs': 'x',
};

/// A test for each of [seeds].
void sameReadsFor(List<int> seeds) {
  const isbns = ['9788328395084', '9788382220773'];

  for (final seed in seeds) {
    test('the same steps leave the same files ($seed)', () async {
      final random = Random(seed);
      final both = Steps()..now = DateTime.utc(2026, 12, 11, 8, 0, 0, 0, 250);
      final Steps(:home, :pools) = both;
      for (final isbn in isbns) {
        both.put('data/ebook_maps/$isbn.json', _map(isbn));
      }
      Future<void> register(String isbn, List<Chapter>? chapters) => both.step(
        'register',
        {
          'isbn': isbn,
          'title': 'Książka $isbn',
          'author': random.nextBool() ? '' : 'Ktoś',
          'pages': random.nextBool() ? 100 : null,
          'chapters': chapters == null
              ? null
              : [
                  for (final one in chapters) [one.start, one.title],
                ],
        },
        () async {
          final args = both.last;
          final book = home.register(
            isbn: isbn,
            title: args['title']! as String,
            author: args['author']! as String,
            pages: args['pages'] as int?,
            chapters: chapters,
          );
          return [book.label, book.pages, book.chapters.length];
        },
      );
      for (final isbn in isbns) {
        await register(isbn, [
          (start: 3, title: 'Wstęp ś'),
          (start: 30, title: 'Dalej'),
        ]);
        both.now = both.now.add(const Duration(seconds: 30));
      }

      final photos = <String, PhotoRecord>{};
      var offset = 200;
      Future<void> state() => both.step('state', {}, () async {
        final snap = await home.snapshot(pools);
        return [
          isoDay(snap.today),
          snap.book?.isbn,
          snap.openStart?.sha,
          snap.escapedToday,
          snap.escapesLeft,
          snap.verdict.locked,
          snap.verdict.reason,
          [
            for (final view in snap.sessions)
              [
                view.session.id,
                view.status,
                view.book?.isbn,
                view.session.minutes,
                [for (final row in view.verdicts) row.id],
                view.lastVerdict?.id,
              ],
          ],
        ];
      });
      for (var n = 0; n < 60; n++) {
        if (n > 0) {
          await state();
          await both.step('text', {}, () async {
            final snap = await home.snapshot(pools);
            return [
              snap.statusLines(recent: 3),
              snap.glyphLines(recent: 5),
              snap.toastBody,
              snap.toastIcon,
              [for (final view in snap.sessions) sessionGlyphs(view)],
              if (snap.book case final book?) bookGlyphs(book) else null,
            ];
          });
          await both.step('json', {}, () async {
            return pythonJsonEncode(home.stateJson(await home.snapshot(pools)));
          });
        }
        both.now = both.now.add(
          Duration(
            minutes: random.nextInt(random.nextInt(5) == 0 ? 900 : 9),
            microseconds: random.nextInt(2000000),
          ),
        );
        final now = both.now;
        switch (random.nextInt(13)) {
          case 0:
            await register(isbns[random.nextInt(2)], null);
          case 1:
            final isbn = isbns[random.nextInt(2)];
            final at = random.nextBool()
                ? null
                : Moment(
                    now.add(Duration(minutes: 20 - random.nextInt(60))),
                    const Duration(hours: 1),
                  );
            await both.step('switch', {'isbn': isbn, 'at': at?.toString()}, () {
              return exclusive(
                home.dataFolder,
                () async => '${home.switchBook(isbn, at: at).registeredAt}',
              );
            });
          case 2:
            await both.step('regrant', {}, () async {
              return [for (final row in await home.regrant(pools)) row.id];
            });
          case 3:
            await both.step('auto', {}, () async {
              return [(await home.autoGrant(pools))?.id];
            });
          case 12:
            final kind = random.nextBool() ? Kind.escape : Kind.escapeUndone;
            await both.step('escape', {'kind': kind}, () async {
              final day = isoDay(Moment.local(now).localDay);
              return home.ledger.append(
                Entry(id: '$kind:$day', kind: kind, day: day),
              );
            });
          case 4 || 5:
            // A paper session: two photos, then its verdict.
            final page = 1 + random.nextInt(60);
            final length = random.nextInt(25);
            final end = Moment(now, const Duration(hours: 1));
            final start = Moment(
              now.subtract(Duration(seconds: 60 + 40 * length)),
              const Duration(hours: 1),
            );
            for (final (role, at, number) in [
              ('a', start, page),
              ('b', end, page + length),
            ]) {
              final sha = '$seed-$n-$role'.padRight(20, 'f');
              photos[sha] = PhotoRecord(
                sha: sha,
                name: '$role.jpg',
                takenAt: '$at',
                uploadedAt: '$end',
                kind: PhotoWord.page,
                page: number,
                pageSource: random.nextBool() ? PhotoWord.typed : '',
              );
            }
            if (buildSessions(usablePages(photos)).lastOrNull?.end.takenAt !=
                '$end') {
              photos.removeWhere((sha, _) => sha.startsWith('$seed-$n-'));
              continue;
            }
            final passed = random.nextInt(3) > 0;
            final missing = passed ? <String>[] : ['ą', 'b'];
            await both.step(
              'verdict',
              {
                'photos': {
                  for (final MapEntry(:key, :value) in photos.entries)
                    key: value.toRow(),
                },
                'verdict': {
                  'passed': passed,
                  'feedback': '😀ż' * 800,
                  'grader': 'claude:haiku',
                  'floor_waived': random.nextInt(5) == 0,
                },
                'missing': missing,
                'summary': '\u2003 streszczenie😀 ' * 90,
              },
              () async {
                home.savePhotos(photos);
                final args = both.last;
                final session = buildSessions(usablePages(photos)).last;
                final said = args['verdict']! as Map<String, Object?>;
                final row = await exclusive(
                  home.dataFolder,
                  () => home.recordVerdict(
                    home.ledger.load().bookAt(session.end.taken),
                    session,
                    Verdict(
                      passed: passed,
                      feedback: said['feedback']! as String,
                      grader: 'claude:haiku',
                      missing: missing,
                      floorWaived: said['floor_waived']! as bool,
                    ),
                    args['summary']! as String,
                    pools,
                  ),
                );
                return [row?.id];
              },
            );
          default:
            final isbn = isbns[random.nextInt(8) == 0 ? 1 : 0];
            final length = random.nextInt(9000);
            final from = offset;
            if (random.nextInt(4) > 0) offset += length;
            if (offset > 89000) offset = 200;
            final seconds = length ~/ const [10, 20, 60][random.nextInt(3)];
            final start = now.subtract(Duration(seconds: seconds + 5));
            final zone = Duration(hours: random.nextInt(2));
            final request = <String, Object?>{
              'session': random.nextInt(15) == 0 ? 'x' : 'read-$seed-$n-app',
              'isbn': random.nextInt(20) == 0 ? '1' : isbn,
              'start_offset': random.nextInt(25) == 0 ? 5.0 : from,
              'end_offset': from + length,
              'started_at': '${Moment(start, zone)}',
              'ended_at': switch (random.nextInt(25)) {
                0 => null,
                1 => '2026-12-11T10:00:00',
                2 => '${Moment(now.add(const Duration(hours: 1)), zone)}',
                _ =>
                  '${Moment(now.subtract(const Duration(seconds: 2)), zone)}',
              },
              'text_sha': random.nextInt(25) == 0 ? null : 'sha-$isbn',
            };
            Future<Object?> send() async {
              final said = await home.recordRead(request);
              return [said.ok, said.code, said.data];
            }

            await both.step('read', {'request': request}, send);
            if (random.nextInt(6) == 0) {
              await both.step('read', {'request': request}, send);
            }
            await both.step('credit', {}, () async {
              return [for (final row in await home.creditReads(pools)) row.id];
            });
        }
      }
      final said = await both.compare([
        'data/ledger.json',
        'data/ebook_sessions.json',
      ]);
      expect('$said', contains('recorded'));
    });
  }
}
