import 'dart:convert';
import 'dart:typed_data';

import 'package:book_guard_app/src/backup_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_share.dart';

Uint8List _b(String text) => Uint8List.fromList(utf8.encode(text));

/// 2026-12-25: 25 pages were read, and the photo of the last one was taken
/// for a new start. Whatever happens to the app between the two photos, the
/// second must be offered, and sent, as the stop.
void main() {
  final startAt = DateTime.now().subtract(const Duration(minutes: 40));
  late FakeShare share;
  late MemoryStore folder; // /sdcard/BookGuard
  late MemoryStore data; // the app's own folder

  setUp(() {
    share = FakeShare();
    folder = MemoryStore();
    data = MemoryStore();
  });

  /// The app started from nothing: a kill, an update, a phone turned off.
  Future<GuardApi> launch({bool backup = true}) async {
    var store = data as LocalStore;
    if (backup) {
      final mirrored = MirroredStore(data, folder);
      await mirrored.restore();
      store = mirrored;
    }
    return GuardApi(share.dav(), store: store);
  }

  Future<void> takeStart(GuardApi api) => api.queuePhoto(
    'start',
    'a.jpg',
    _b('page 31'),
    page: 31,
    takenAt: startAt,
  );

  Future<int?> openStart(GuardApi api) async =>
      localView(await api.cachedState(), await api.journal.load())?.openStart;

  /// Reads on, then checks the one session and what reaches the PC.
  Future<void> finish(GuardApi api) async {
    expect(await openStart(api), 31);
    await api.queuePhoto('stop', 'b.jpg', _b('page 55'), page: 55);
    final view = localView(await api.cachedState(), await api.journal.load())!;
    final session = view.needSummary.single;
    expect((session.startPage, session.endPage, session.pages), (31, 55, 25));
    share.down = false;
    expect(await api.flush(), 0);
    expect(share.files.keys.where((k) => k.endsWith('.jpg')), [
      'Reading/inbox/start_a.jpg',
      'Reading/inbox/stop_b.jpg',
    ]);
  }

  test('offline, the app killed', () async {
    share.down = true;
    await takeStart(await launch(backup: false));
    await finish(await launch(backup: false));
  });

  test('offline, removed and installed again', () async {
    share.down = true;
    await takeStart(await launch());
    data = MemoryStore();
    await finish(await launch());
  });

  test('removed twice with a restart in between, offline all along', () async {
    share.down = true;
    await takeStart(await launch());
    data = MemoryStore();
    await launch();
    await launch();
    data = MemoryStore();
    await finish(await launch());
  });

  test('sent and read, then removed: the snapshot knows the start', () async {
    final api = await launch();
    await takeStart(api);
    await api.flush();
    share.putText(
      'Reading/state.json',
      jsonEncode({
        'open_start': {'page': 31},
        'photos': [
          {
            'name': 'start_a.jpg',
            'file': 'processed/0123456789ab-start_a.jpg',
            'kind': 'page',
            'status': 'ok',
          },
        ],
      }),
    );
    await api.fetchState();
    share.down = true;
    data = MemoryStore();
    final again = await launch();
    expect((await again.cachedState())?.openStart, 31);
  });

  test('photos taken before the backup was allowed join the old', () async {
    share.down = true;
    await takeStart(await launch());
    // Installed again, the access not given yet: the stop is photographed.
    data = MemoryStore();
    final bare = await launch(backup: false);
    await bare.queuePhoto('stop', 'b.jpg', _b('page 55'), page: 55);
    // Then it is given.
    final api = await launch();
    expect(
      [for (final e in await api.journal.load()) e.name],
      ['start_a.jpg', 'stop_b.jpg'],
    );
    final view = localView(null, await api.journal.load())!;
    expect(view.needSummary.single.pages, 25);
    share.down = false;
    expect(await api.flush(), 0);
    expect(share.files, contains('Reading/inbox/start_a.jpg'));
    expect(share.files, contains('Reading/inbox/stop_b.jpg'));
  });
}
