import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/iso_offset.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/refused_photos.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_share.dart';
import '../support/journal_fixtures.dart';

const _noTime = 'no EXIF capture time';

/// A snapshot showing [refused] (name to reason) and [accepted] photos.
GuardState _state(
  Map<String, String> refused, {
  List<String> accepted = const [],
}) => GuardState.fromJson({
  'photos': [
    for (final name in accepted)
      {
        'name': name,
        'file': 'processed/0123456789ab-$name',
        'kind': 'page',
        'status': 'ok',
      },
    for (final MapEntry(key: name, value: reason) in refused.entries)
      {
        'name': name,
        'file': 'processed/ba9876543210-$name',
        'kind': 'page',
        'status': 'rejected',
        'reason': reason,
      },
  ],
});

void main() {
  final start = journalEntry('start_a.jpg', 'start', 31, 0);
  final stop = journalEntry('stop_b.jpg', 'stop', 55, 32);

  group('the next step after a refusal', () {
    test('a start the PC refused stays open (2026-12-25)', () {
      final view = localView(_state({start.name: _noTime}), [start])!;
      expect(view.openStart, 31);
    });

    test('also once the journal has it marked as read', () {
      final view = localView(_state({start.name: _noTime}), [start.asSeen()])!;
      expect(view.openStart, 31);
    });

    test('a refused start and a refused stop still make the session', () {
      final view = localView(
        _state({start.name: _noTime, stop.name: _noTime}),
        [start, stop],
      )!;
      expect(view.openStart, isNull);
      final session = view.needSummary.single;
      expect((session.startPage, session.endPage), (31, 55));
      expect((session.pages, session.minutes), (25, 32));
    });

    test('a start too late to count is not open', () {
      final state = _state({start.name: '$lateUploadReason: 2026-12-01'});
      expect(localView(state, [start]), isNull);
    });

    test('a photo of an unknown page is not open', () {
      final blank = journalEntry('start_a.jpg', 'start', null, 0);
      expect(localView(_state({blank.name: 'no page'}), [blank]), isNull);
    });

    test('a start taken again counts only once', () {
      final again = journalEntry('start_c.jpg', 'start', 33, 2);
      final state = _state({start.name: _noTime}, accepted: [again.name]);
      expect(refusedPhotos(state, [start, again]), isEmpty);
      expect(localView(state, [start, again]), isNull);
    });

    test('nothing stays open before a photo the PC took', () {
      final state = _state({start.name: _noTime}, accepted: [stop.name]);
      expect(localView(state, [start, stop]), isNull);
      // The number still goes up again: the PC then pairs the two itself.
      expect(refusedPhotos(state, [start, stop]).single.name, start.name);
    });

    test('no snapshot, nothing refused', () {
      expect(refusedPhotos(null, [start]), isEmpty);
    });
  });

  group('resendRefused', () {
    late FakeShare share;
    late GuardApi api;

    setUp(() {
      share = FakeShare();
      api = GuardApi(share.dav(), store: MemoryStore());
    });

    List<String> asked() => [
      for (final path in share.files.keys)
        if (path.startsWith('Reading/requests/')) share.text(path)!,
    ];

    test('sends the page and the time again, once per photo', () async {
      await api.journal.add(start);
      final state = _state({start.name: _noTime});
      final now = start.takenAt.add(const Duration(hours: 1));
      await api.resendRefused(state, now: now);
      await api.flush();
      expect(asked().single, contains('"type":"type_page"'));
      expect(asked().single, contains('"photo":"start_a.jpg"'));
      expect(asked().single, contains('"page":31'));
      expect(
        asked().single,
        contains('"taken_at":"${isoWithOffset(start.takenAt)}"'),
      );
      expect((await api.journal.load()).single.resent, isTrue);
      await api.resendRefused(state, now: now);
      await api.flush();
      expect(asked(), hasLength(1));
      // The page read stays on the phone's own record of the photo.
      expect((await api.journal.load()).single.page, 31);
    });

    test('with no network it waits in the outbox', () async {
      share.down = true;
      await api.journal.add(start);
      await api.resendRefused(
        _state({start.name: _noTime}),
        now: start.takenAt,
      );
      expect(await api.flush(), greaterThan(0));
      share.down = false;
      await api.flush();
      expect(asked(), hasLength(1));
    });

    test('a photo over 7 days old is left alone', () async {
      await api.journal.add(start);
      await api.resendRefused(
        _state({start.name: _noTime}),
        now: start.takenAt.add(maxUploadDelay),
      );
      await api.flush();
      expect(asked(), isEmpty);
    });
  });
}
