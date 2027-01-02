/// When the command `lock` shows the lock, and what its exit code says.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/lock_verb.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/lock/lock_program.dart';
import 'package:book_guard_pc/src/sync/ledger_sync.dart';
import 'package:book_guard_pc/src/sync/session.dart';
import 'package:gatelock/gatelock.dart';
import 'package:test/test.dart';

import 'steps.dart';

void main() {
  late Steps files;
  late List<LockFlags> shown;
  late List<Duration?> waits;
  late List<String> said;
  late bool hasScreen;
  late void Function() onWait;
  setUp(() {
    files = Steps()..now = DateTime(2027, 1, 13, 15, 45);
    files.home.dataFolder.createSync(recursive: true);
    shown = [];
    waits = [];
    said = [];
    hasScreen = true;
    onWait = () {};
  });

  Future<int> lock([List<String> flags = const []]) {
    final program = Program(
      files.home,
      isSandbox: true,
      emit: said.add,
      complain: said.add,
      pools: files.pools,
      waitForScreen: ({limit}) async {
        waits.add(limit);
        onWait();
        return hasScreen;
      },
      showLock: (flags) async {
        shown.add(flags);
        return 7;
      },
      ledgerSync: LedgerSync(
        files.home,
        SyncSession('${files.folder.path}/config', warn: (_) {}),
        isSandbox: true,
      ),
    );
    return CommandLine(
      program.lockVerb,
      emit: said.add,
      complain: said.add,
    ).start(['lock', ...flags]);
  }

  void credit(int pages, {bool bonus = true, String day = '2027-01-13'}) =>
      files.home.ledger.append(
        Entry(
          id: 'session:$day:$pages',
          kind: Kind.credit,
          day: day,
          amount: pages,
          detail: {
            'ended_at': '${files.now.millisecondsSinceEpoch ~/ 1000 - 3600}',
            if (bonus) 'bonus': '1',
          },
        ),
      );

  const real = ['--production'];
  const evening = ['--production', '--evening'];

  test('pages are missing: it locks, and gives the code of the lock', () async {
    expect(await lock(), 7);
    expect(await lock(real), 7);
    expect(await lock(evening), 7);
    expect(shown, [
      (isReal: false, isEvening: false, today: null),
      (isReal: true, isEvening: false, today: null),
      (isReal: true, isEvening: true, today: null),
    ]);
    // By day as long as it takes, in the evening 10 s.
    expect(waits, [null, const Duration(seconds: 10)]);
  });

  test('enough was read: no lock', () async {
    credit(300);
    for (final flags in [<String>[], real, evening]) {
      expect(await lock(flags), 0);
    }
    expect(shown, isEmpty);
  });

  test('what was read during the wait for the screen counts', () async {
    onWait = () => credit(300);
    expect(await lock(real), 0);
    expect(shown, isEmpty);
  });

  test('in the evening only the bonus counts', () async {
    credit(300, bonus: false);
    expect(await lock(real), 0);
    expect(await lock(evening), 7);
  });

  test('a ledger that cannot be read: it fails, as in Python', () async {
    // No page could open such a lock, so the unit tries again instead.
    files.home.ledger.file.writeAsStringSync('{"rows": [');
    for (final flags in [real, evening]) {
      await expectLater(lock(flags), throwsFormatException);
    }
    expect(shown, isEmpty);
  });

  test('no key: no lock by day, as no page could open it', () async {
    files.key.deleteSync();
    expect(await lock(real), 0);
    expect(waits, isEmpty);
    expect(await lock(evening), 7);
  });

  test('no screen in the evening: code 3 and no lock', () async {
    hasScreen = false;
    expect(await lock(evening), EveningExit.noX);
    expect(shown, isEmpty);
  });

  test('after the night lock of today there is none, but in the '
      'evening chain', () async {
    final stamp = DateTime(2027, 1, 13, 15).millisecondsSinceEpoch ~/ 1000;
    files.home.nightLockdown.writeAsStringSync('$stamp\n');
    expect(await lock(real), 0);
    expect(await lock(evening), 7);
    files.home.nightLockdown.writeAsStringSync('${stamp - 86400}\n');
    expect(await lock(real), 7);
  });

  test('a morning that was done in time holds it until its end', () async {
    files.now = DateTime(2027, 1, 13, 9);
    final row = <String, Object?>{
      'date': '2027-01-13',
      'outcome': 'completed',
      'exempt_until': DateTime(2027, 1, 13, 11).toUtc().toIso8601String(),
    };
    row['hmac'] = LogIntegrity(keyFile: files.key, warn: (_) {}).sign(row);
    files.home.morningSession.writeAsStringSync(jsonEncode(row));
    expect(await lock(real), 0);
    files.now = DateTime(2027, 1, 13, 11);
    expect(await lock(real), 7);
  });

  test('another day is for a demo only', () async {
    credit(300);
    expect(await lock(['--today', '2027-01-15']), 7);
    expect(shown.single.today, '2027-01-15');
    expect(await lock(['--today', '2027-01-13']), 0);
    expect(await lock([...real, '--today', '2027-01-15']), 2);
    expect(shown, hasLength(1));
  });

  test('the window gets the same flags', () {
    expect(
      lockArguments((isReal: true, isEvening: true, today: null)),
      evening,
    );
    expect(
      lockArguments((isReal: false, isEvening: false, today: '2027-01-15')),
      ['--today', '2027-01-15'],
    );
  });

  test('the state for the app is written before the lock', () async {
    await lock();
    expect(files.home.next.existsSync(), isTrue);
    expect(
      jsonDecode(File('${files.ours}/Reading/state.json').readAsStringSync()),
      isA<Map<String, Object?>>(),
    );
  });
}
