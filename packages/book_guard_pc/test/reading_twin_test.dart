/// Sessions, pace and lock in Dart and in Python: the same files and days give
/// the same numbers.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/daily_lock.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session_pairing.dart';
import 'package:book_guard_pc/src/session_times.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'twin.dart';

void main() {
  late Directory folder;
  late BookHome home;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('book_guard_reading');
    home = BookHome.sandbox(folder.path, warn: (_) {});
  });
  tearDown(() => folder.deleteSync(recursive: true));

  final random = Random(11);
  String shaOf(Object? of) => '${sha256.convert(utf8.encode('$of'))}';

  test('both make the same sessions', () async {
    var made = 0;
    for (var round = 0; round < 15; round++) {
      // Half the rounds lie before the day on which the check page went.
      var at = DateTime.utc(2026, round.isEven ? 11 : 12, 5, 6);
      var page = 10;
      final photos = <String, PhotoRecord>{};
      final breaks = <Moment>[];
      final rows = <Entry>[];
      for (var n = 0; n < 40; n++) {
        at = at.add(
          Duration(
            seconds: const [20, 50, 400, 1500, 4000, 30000][random.nextInt(6)],
            microseconds: random.nextInt(3),
          ),
        );
        page = max(1, page + random.nextInt(14) - 3);
        final moment = Moment(at, Duration(hours: random.nextInt(3)));
        if (random.nextInt(12) == 0) breaks.add(moment);
        if (random.nextInt(9) == 0) {
          rows.add(
            Entry(
              id: 'start:$n',
              kind: startKind,
              day: '2026-12-01',
              detail: {'at': '$moment', 'page': '$page'},
            ),
          );
          continue;
        }
        final sha = shaOf('$round $n');
        photos[sha] = PhotoRecord(
          sha: sha,
          name: random.nextInt(6) == 0 ? 'check1_a.jpg' : 'ż$n.jpg',
          takenAt: '$moment',
          uploadedAt: '$moment',
          kind: random.nextInt(10) == 0 ? 'isbn' : 'page',
          page: page,
          status: random.nextInt(10) == 0 ? 'rejected' : 'ok',
        );
      }
      home.savePhotos(photos);
      final before = home.photos.readAsBytesSync();
      final plain = buildSessions(
        pagesOf(Ledger(rows), home.loadPhotos()),
        breaks,
      );
      home.sessionTimes.writeAsStringSync(
        jsonEncode({
          for (final one in plain)
            if (random.nextBool())
              one.id: {
                'start': '${_later(one.start.taken, random.nextInt(900) - 99)}',
                'end': random.nextBool()
                    ? 'no time'
                    : '${_later(one.end.taken, 99 - random.nextInt(900))}',
              },
        }),
      );
      if (plain.isNotEmpty) {
        rows.add(
          Entry(
            id: 'retime:${plain.last.id}',
            kind: retimeKind,
            day: '2026-12-01',
            detail: {'start': '${_later(plain.last.start.taken, -600)}'},
          ),
        );
      }
      final ledger = Ledger(rows);
      final pages = pagesOf(ledger, home.loadPhotos());
      final sessions = buildSessions(pages, breaks);
      for (final one in sessions) {
        one
          ..narrow(home.loadTimes())
          ..widen(home.widened(ledger));
      }
      made += sessions.length;
      expect(
        [
          [
            for (final one in sessions)
              [
                one.id,
                one.pages,
                one.checkPage,
                one.check?.sha,
                '${one.startedAt}',
                '${one.endedAt}',
                one.minutes,
                one.state,
                [for (final photo in one.evidence) photo.sha],
              ],
          ],
          openStart(pages, breaks)?.sha,
        ],
        await askPython('reading_twin.py', {
          'do': 'sessions',
          'photos': home.photos.path,
          'times': home.sessionTimes.path,
          'breaks': [for (final at in breaks) '$at'],
          'rows': [for (final row in rows) row.payload()],
        }),
      );
      expect(home.photos.readAsBytesSync(), before);
    }
    expect(made, greaterThan(60));
  });

  test('both give the same pace and lock', () async {
    final first = utcDay(2026, 10, 2);
    for (var round = 0; round < 12; round++) {
      Set<DateTime> some(int count) => {
        for (var n = 0; n < count; n++) addDays(first, random.nextInt(150)),
      };
      final off = DaysOff(free: some(12), sick: some(8));
      final rows = [
        Entry(
          id: 'book:1',
          kind: Kind.book,
          day: '2026-10-02',
          detail: const {'isbn': '978', 'title': 'A', 'pages': '90'},
          createdAt: '2026-10-02T06:00:00+00:00',
        ),
        for (var n = 0; n < 150; n++)
          if (random.nextInt(3) > 0)
            Entry(
              id: 'session:$n',
              kind: random.nextInt(25) == 0 ? Kind.ease : Kind.credit,
              day: isoDay(addDays(first, n)),
              amount: random.nextInt(const [30, 60, 90][round % 3]),
              detail: {
                'isbn': '978',
                'end_page': '${random.nextInt(95)}',
                if (random.nextInt(4) == 0) 'bonus': '1',
              },
            ),
      ];
      final days = [
        for (var n = 17; n < 150; n += 1 + random.nextInt(9)) addDays(first, n),
      ];
      final ledger = Ledger(rows);
      final ours = [
        for (final day in days)
          if (ledger.pace(day, off) case final now)
            [
              now.plan.target,
              now.plan.carriedDebt,
              now.plan.carriedCredit,
              now.plan.pages,
              now.plan.line,
              now.behind,
              now.finishedBooks,
              now.pagesToday,
              now.daysLeft,
              now.required,
              now.bonus,
              now.bonusAt,
              now.unplaced,
              0,
              0,
              [
                for (final kept in const [true, false])
                  for (final escaped in const [true, false])
                    for (final late in const [true, false])
                      if (dailyLock(
                            now,
                            keptYesterday: kept,
                            sick: off.sick.contains(day),
                            free: off.isFree(day),
                            escaped: escaped,
                            afterSlot: late,
                          )
                          case (:final locked, :final reason))
                        [locked, reason],
              ],
            ],
      ];
      expect(
        ours,
        await askPython('reading_twin.py', {
          'do': 'pace',
          'rows': [for (final row in rows) row.payload()],
          'free': off.free.map(isoDay).toList(),
          'sick': off.sick.map(isoDay).toList(),
          'days': days.map(isoDay).toList(),
        }),
      );
    }
  });
}

Moment _later(Moment at, int seconds) =>
    Moment(at.at.add(Duration(seconds: seconds)), at.offset);
