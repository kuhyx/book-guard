/// Two PCs that share one ledger: one runs Dart and the other Python.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/sync/ledger_sync.dart';
import 'package:book_guard_pc/src/sync/session.dart';
import 'package:crdt_sync/crdt_sync.dart';
import 'package:crdt_sync/crdt_sync_io.dart';
import 'package:test/test.dart';

import 'memory_store.dart';
import 'twin.dart';

const _cheap = Argon2Params(memoryKiB: 8, iterations: 1, parallelism: 1);

void main() {
  late Directory folder;
  late MemoryStore store;
  late List<String> warned;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('book_guard_sync');
    addTearDown(() => folder.deleteSync(recursive: true));
    store = MemoryStore();
    warned = [];
    for (final pc in ['dart', 'python']) {
      File('${folder.path}/$pc.key').writeAsStringSync('the key of $pc');
      File('${folder.path}/$pc/home/.config/crdt-sync/password')
        ..createSync(recursive: true)
        ..writeAsStringSync('a test password\n');
    }
  });

  BookHome homeOf(String pc) => BookHome.sandbox(
    '${folder.path}/$pc',
    keyFile: File('${folder.path}/$pc.key'),
    clock: () => DateTime.utc(2027, 1, 2, 8),
    warn: warned.add,
  );

  void add(
    String pc,
    String id,
    String at, {
    int amount = 7,
    String day = '2026-12-30',
  }) => homeOf(pc).ledger.append(
    Entry(
      id: id,
      kind: Kind.credit,
      day: day,
      amount: amount,
      detail: const {'title': 'Zażółć 😀', 'isbn': '9788328395084'},
      createdAt: at,
      device: pc,
    ),
  );

  SyncSession sessionOf(String pc) =>
      SyncSession('${folder.path}/$pc/home/.config', warn: warned.add);

  Future<SyncResult> ours() => LedgerSync(
    homeOf('dart'),
    sessionOf('dart'),
    isSandbox: true,
    open: () async => store,
    params: _cheap,
  ).run();

  Future<SyncResult> theirs() async {
    final answer =
        (await askPython(
              'sync_twin.py',
              {
                'root': '${folder.path}/python',
                'key': '${folder.path}/python.key',
                'files': store.files,
              },
              environment: {
                'HOME': '${folder.path}/python/home',
                'PYTHONUSERBASE': '${Platform.environment['HOME']}/.local',
              },
            ))!
            as Map;
    store
      ..files = (answer['files'] as Map).cast()
      ..puts.addAll((answer['puts'] as List).cast());
    final said = answer['said'] as Map;
    return (
      ok: said['ok'] as bool,
      merged: said['merged'] as int,
      reason: said['reason'] as String,
    );
  }

  List<Map<String, Object?>> rows(String pc) => [
    for (final entry in homeOf(pc).ledger.load().entries) entry.payload(),
  ];

  test('each takes the rows of the other, in the order of time', () async {
    add('dart', 'session:a', '2026-12-30T10:00:00.123456+00:00');
    add('dart', 'session:c', '2027-01-01T10:00:00+00:00');
    add('python', 'session:b', '2026-12-31T10:00:00.999999+00:00');
    add('python', 'session:d', 'no time', amount: 0, day: '2027-01-01');
    expect(await ours(), (
      ok: true,
      merged: 0,
      reason: 'pushed 2 rows, took 0',
    ));
    expect(await theirs(), (
      ok: true,
      merged: 2,
      reason: 'pushed 2 rows, took 2',
    ));
    expect(await ours(), (
      ok: true,
      merged: 2,
      reason: 'pushed 2 rows, took 2',
    ));
    // A row without a time keeps its place, so that place is not the same.
    List<Map<String, Object?>> timed(String pc) => [
      for (final row in rows(pc))
        if (row['entry_id'] != 'session:d') row,
    ];
    expect(timed('python').map((row) => row['entry_id']), [
      'session:a',
      'session:b',
      'session:c',
    ]);
    expect(timed('dart'), timed('python'));
    expect(rows('dart'), unorderedEquals(rows('python')));

    // Each sends what it took; then nothing is written any more.
    await theirs();
    await ours();
    store.puts.clear();
    expect((await ours()).merged, 0);
    expect((await theirs()).merged, 0);
    expect(store.puts, isEmpty);
    expect(
      store.files.values.where((text) => text.contains('Zaż')),
      isEmpty,
      reason: 'the store is sealed',
    );
  });

  test('a failure is said, and the file stays as it is', () async {
    add('dart', 'session:a', '2026-12-30T10:00:00+00:00');
    add('python', 'session:b', '2026-12-31T10:00:00+00:00');
    await theirs();
    store.isDown = true;
    final down = await ours();
    expect(down.ok, isFalse);
    expect(down.reason, startsWith('sync failed: '));
    store.isDown = false;
    File('${sessionOf('dart').config}/crdt-sync/password')
        .writeAsStringSync('another password');
    expect((await ours()).ok, isFalse);
    expect(rows('dart'), hasLength(1));
    File('${sessionOf('dart').config}/crdt-sync/password')
        .writeAsStringSync('a test password');

    // The rows cannot be signed: the next sync has to ask for them again.
    final key = File('${folder.path}/dart.key');
    final away = key.renameSync('${key.path}.away');
    expect((await ours()).ok, isFalse);
    away.renameSync(key.path);
    expect((await ours()).merged, 1);
    expect(rows('dart'), hasLength(2));
  });

  test('a sandbox and a PC without settings do not sync', () async {
    for (final sandbox in [true, false]) {
      final done = await LedgerSync(
        homeOf('dart'),
        sessionOf('dart'),
        isSandbox: sandbox,
      ).run();
      expect(done.ok, isTrue);
      expect(done.reason, contains(sandbox ? 'sandbox' : 'does not sync'));
    }
  });

  test('a new PC makes its session from the newest that works', () async {
    final session = SyncSession(
      sessionOf('dart').config,
      warn: warned.add,
      exchange: (token) async => token == 'dead'
          ? throw FirebaseAuthError('TOKEN_EXPIRED')
          : FirebaseCredentials(
              idToken: 'new',
              refreshToken: token,
              expiresAt: DateTime.utc(2027),
            ),
    );
    Future<void> app(String name, String token, int day) async {
      final file = File('${session.config}/$name/firebase_auth.json');
      await FileCredentialStore(file).save(
        FirebaseCredentials(
          idToken: 'x',
          refreshToken: token,
          expiresAt: DateTime.utc(2026),
        ),
      );
      file.setLastModifiedSync(DateTime.utc(2026, 12, day));
    }

    expect(await session.adopt(), isNull);
    await app('newest', 'dead', 30);
    await app('older', 'good', 20);
    expect(await session.adopt(), 'older');
    expect(warned.single, contains('newest was refused'));
    final own = File('${session.config}/book_guard/firebase_auth.json');
    expect((await FileCredentialStore(own).load())!.refreshToken, 'good');
  });
}
