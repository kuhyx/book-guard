import 'dart:convert';

import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/ebook_fixture.dart';
import '../support/fake_api.dart';
import '../support/fake_share.dart';

void main() {
  late FakeApi api;

  setUp(() {
    api = FakeApi()..files.addAll(ebookFiles());
  });

  EbookRef ref() => ebookState().book!.ebook!;

  group('download', () {
    test('the text and its map are kept on the device', () async {
      final book = await api.syncEbook(ebookIsbn, ref());
      expect(book!.text, ebookText);
      expect(book.map.textSha, shaOf(ebookText));
      api.files.clear(); // the PC is gone
      final kept = await api.cachedEbook(ebookIsbn);
      expect(kept!.text, ebookText);
      expect(kept.map.pageAt(0), 10);
    });

    test('an unchanged text is not downloaded again', () async {
      await api.syncEbook(ebookIsbn, ref());
      api.fetched.clear();
      await api.syncEbook(ebookIsbn, ref());
      expect(api.fetched, ['ebooks/$ebookIsbn.map.json']);
    });

    test('a text that does not match its sha256 is refused', () async {
      api.files['ebooks/$ebookIsbn.txt'] = utf8.encode('tampered');
      expect(await api.syncEbook(ebookIsbn, ref()), isNull);
      expect(await api.cachedEbook(ebookIsbn), isNull);
    });

    test('offline it keeps what it has', () async {
      await api.syncEbook(ebookIsbn, ref());
      final share = FakeShare()..down = true;
      final offline = GuardApi(share.dav(), store: api.store);
      final kept = await offline.syncEbook(ebookIsbn, ref());
      expect(kept!.text, ebookText);
    });

    test('a missing or broken map leaves nothing to read', () async {
      api.files.remove('ebooks/$ebookIsbn.map.json');
      expect(await api.syncEbook(ebookIsbn, ref()), isNull);
      api.files['ebooks/$ebookIsbn.map.json'] = utf8.encode('[1]');
      expect(await api.syncEbook(ebookIsbn, ref()), isNull);
      api.files['ebooks/$ebookIsbn.map.json'] = utf8.encode('{nope');
      expect(await api.syncEbook(ebookIsbn, ref()), isNull);
      api.files.remove('ebooks/$ebookIsbn.txt');
      api.files['ebooks/$ebookIsbn.map.json'] =
          ebookFiles()['ebooks/$ebookIsbn.map.json']!;
      expect(await api.syncEbook(ebookIsbn, ref()), isNull);
    });
  });

  group('reading', () {
    test('the position and the font size are remembered', () async {
      expect(await api.readingPosition(ebookIsbn), isNull);
      await api.savePosition(ebookIsbn, 1234);
      expect(await api.readingPosition(ebookIsbn), 1234);
      expect(await api.savedFontSize(), isNull); // the reader picks one
      await api.saveFontSize(22);
      expect(await api.savedFontSize(), 22);
    });

    test('a start is kept at the tap and survives a restart', () async {
      final start = ReadingStart(
        id: 'abcdef0123456789',
        isbn: ebookIsbn,
        offset: 400,
        startedAt: DateTime.utc(2026, 10, 23, 18),
        textSha: shaOf(ebookText),
      );
      await api.startReading(start);
      final restarted = GuardApi(FakeShare().dav(), store: api.store);
      final kept = await restarted.readingStart(ebookIsbn);
      expect(kept!.offset, 400);
      expect(kept.startedAt, DateTime.utc(2026, 10, 23, 18));
      await restarted.cancelReading(ebookIsbn);
      expect(await restarted.readingStart(ebookIsbn), isNull);
    });

    test('a start left with too little read survives a restart', () async {
      final left = ReadingStart(
        id: 'abcdef0123456789',
        isbn: ebookIsbn,
        offset: 400,
        startedAt: DateTime.utc(2026, 10, 23, 18),
        textSha: shaOf(ebookText),
        before: (pages: 3, seconds: 400),
      ).paused(DateTime.utc(2026, 10, 23, 18, 1));
      await api.startReading(left);
      final kept = (await api.readingStart(ebookIsbn))!;
      expect(kept.before, (pages: 3, seconds: 400));
      expect(kept.pausedAt, DateTime.utc(2026, 10, 23, 18, 1));
    });

    test('a start stored by an older app has nothing before it', () async {
      await api.store.write(
        'ebook/$ebookIsbn.start.json',
        utf8.encode(
          jsonEncode({
            'id': 'abcdef0123456789',
            'isbn': ebookIsbn,
            'offset': 400,
            'started_at': '2026-10-23T18:00:00.000Z',
            'text_sha': shaOf(ebookText),
          }),
        ),
      );
      final kept = (await api.readingStart(ebookIsbn))!;
      expect(kept.before, (pages: 0, seconds: 0));
      expect(kept.pausedAt, isNull);
    });

    test('stopping queues the session, asking for nothing more', () async {
      final book = await api.syncEbook(ebookIsbn, ref());
      final start = ReadingStart(
        id: 'abcdef0123456789',
        isbn: ebookIsbn,
        offset: 0,
        startedAt: DateTime.utc(2026, 10, 23, 18),
        textSha: book!.map.textSha,
      );
      await api.startReading(start);
      final end = book.map.offsetAt(20);
      final done = await api.stopReading(
        start,
        end,
        book.map,
        DateTime.utc(2026, 10, 23, 19),
      );
      expect((done.startPage, done.endPage), (10, 20));
      expect(await api.readingStart(ebookIsbn), isNull);
      expect(api.flushes, 1);
      final info = done.info;
      expect(info.id, 'session:ebook-abcdef0123456789');
      expect(info.pages, 10);
      expect(info.minutes, 60);
      expect(info.status, 'credited');
      expect(info.estimated, isTrue);
      expect(info.span, '≈ p. 10-20');
      final queued = await api.store.list('outbox/');
      final path = queued.firstWhere((n) => n.endsWith('.path'));
      final body = queued.firstWhere(
        (n) => n == '${path.substring(0, path.length - 5)}.body',
      );
      final request = jsonDecode(
        utf8.decode((await api.store.read(body))!),
      ) as Map<String, dynamic>;
      expect(request['type'], 'ebook_session');
      expect(request['session'], 'abcdef0123456789');
      expect(request['start_offset'], 0);
      expect(request['end_offset'], end);
      expect(request['text_sha'], shaOf(ebookText));
      expect(request['started_at'], '2026-10-23T18:00:00.000Z');
    });

    test('with the PC off, stopping does not wait for the upload', () async {
      final book = await api.syncEbook(ebookIsbn, ref());
      final share = FakeShare()..down = true;
      final offline = GuardApi(share.dav(), store: api.store);
      await offline.stopReading(
        ReadingStart(
          id: 'abcdef0123456789',
          isbn: ebookIsbn,
          offset: 0,
          startedAt: DateTime.utc(2026, 10, 23, 18),
          textSha: book!.map.textSha,
        ),
        book.map.offsetAt(20),
        book.map,
        DateTime.utc(2026, 10, 23, 19),
      );
      expect(await offline.flush(), 1); // still queued
      share.down = false;
      expect(await offline.flush(), 0);
      expect(
        share.files.keys.where((n) => n.startsWith('Reading/requests/')),
        hasLength(1),
      );
    });

    group('reads the PC joins', () {
      final ended = DateTime.utc(2026, 10, 23, 19);
      late EbookMap map;

      setUp(() async {
        map = (await api.syncEbook(ebookIsbn, ref()))!.map;
      });

      Future<AppSession> read(
        int from,
        int to, {
        required DateTime until,
        ReadBefore before = (pages: 0, seconds: 0),
      }) => api.stopReading(
        ReadingStart(
          id: 'read$from-$to',
          isbn: ebookIsbn,
          offset: map.offsetAt(from),
          startedAt: until.subtract(const Duration(minutes: 5)),
          textSha: map.textSha,
          before: before,
        ),
        map.offsetAt(to),
        map,
        until,
      );

      test('nothing read before', () async {
        expect(await api.readBefore(map, 0, ended), (pages: 0, seconds: 0));
      });

      test('soon after, on the same page, they add up', () async {
        await read(12, 15, until: ended);
        final at = map.offsetAt(15);
        final soon = ended.add(joinGap);
        final before = await api.readBefore(map, at, soon);
        expect(before, (pages: 3, seconds: 300));
        final later = soon.add(const Duration(minutes: 5));
        final whole = await read(15, 17, until: later, before: before);
        expect((whole.startPage, whole.endPage), (12, 17)); // one session
        expect(await api.readBefore(map, map.offsetAt(17), later), (
          pages: 5,
          seconds: 600,
        ));
      });

      test('later, or on another page, it is a new session', () async {
        await read(12, 15, until: ended);
        const none = (pages: 0, seconds: 0);
        final at = map.offsetAt(15);
        final late = ended.add(joinGap + const Duration(seconds: 1));
        expect(await api.readBefore(map, at, late), none);
        expect(await api.readBefore(map, map.offsetAt(17), ended), none);
        // A clock set back is not a break.
        final back = ended.subtract(const Duration(minutes: 1));
        expect(await api.readBefore(map, at, back), none);
      });
    });
  });
}
