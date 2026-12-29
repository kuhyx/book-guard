import 'package:book_guard_app/src/ebook_map.dart';
import 'package:book_guard_app/src/ebook_models.dart';
import 'package:book_guard_app/src/screens/ebook_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reader's exit uses the PC's speed floor (`MIN_SECONDS_PER_PAGE`).
void main() {
  // 1000 characters a page: offset 60000 is 60 pages on.
  const map = EbookMap(
    knots: [(offset: 0, page: 1), (offset: 600000, page: 601)],
    start: 0,
    end: 600000,
    lastPage: 601,
    photos: 0,
  );
  final t0 = DateTime(2026, 11, 18, 20, 10, 47);
  final start = ReadingStart(
    id: 'r',
    isbn: 'x',
    offset: 0,
    startedAt: t0,
    textSha: '',
  );

  test('the floor is 35 s a page', () => expect(minSecondsPerPage, 35));

  test('60 pages in 2275 s count, in 2099 s are too fast', () {
    ReaderExit at(int seconds) =>
        judgeExit(start, 60000, map, t0.add(Duration(seconds: seconds)));
    expect(at(2275), ReaderExit.stop);
    expect(at(2100), ReaderExit.stop);
    expect(at(2099), ReaderExit.tooFast);
  });

  test('the pace is judged over the joined reads too', () {
    ReaderExit after(ReadBefore before) => judgeExit(
      ReadingStart(
        id: 'r',
        isbn: 'x',
        offset: 0,
        startedAt: t0,
        textSha: '',
        before: before,
      ),
      2000, // two pages on
      map,
      t0.add(const Duration(seconds: 60)),
    );
    expect(after((pages: 0, seconds: 0)), ReaderExit.tooFast);
    expect(after((pages: 5, seconds: 185)), ReaderExit.stop); // 245 s for 7
    expect(after((pages: 5, seconds: 184)), ReaderExit.tooFast);
  });

  group('leaving the app', () {
    // As `JOIN_GAP` in book_guard/_ebook_credit.py: change both.
    test('a break of 10 min still joins', () {
      expect(joinGap, const Duration(minutes: 10));
    });

    test('the time away is not reading', () {
      final left = start.paused(t0.add(const Duration(minutes: 3)));
      final back = left.resumed(t0.add(const Duration(minutes: 13)))!;
      expect(back.id, start.id);
      expect(back.pausedAt, isNull);
      expect(back.startedAt, t0.add(const Duration(minutes: 10)));
    });

    test('over 10 min away, it is over', () {
      final left = start.paused(t0.add(const Duration(minutes: 3)));
      expect(left.resumed(t0.add(const Duration(minutes: 14))), isNull);
    });

    test('never left, it goes on for 6 h', () {
      expect(start.resumed(t0.add(const Duration(hours: 6))), same(start));
      expect(start.resumed(t0.add(const Duration(hours: 7))), isNull);
    });
  });
}
