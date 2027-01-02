/// The lock of either version, over a home folder of its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/gate_window.dart' as pc;
import 'package:gatelock_window/nested.dart';

/// The version of the lock.
enum Kind {
  /// `python -m book_guard lock`.
  python,

  /// The folder of `scripts/build_pc.sh`.
  dart;

  /// The other one.
  Kind get twin => this == python ? dart : python;
}

final Directory _tool = File.fromUri(Platform.script).parent;
final String _repo = _tool.parent.parent.parent.path;
final String _real = Platform.environment['HOME'] ?? '/root';

// The packages of the user are found by HOME, which is another one here.
const _python = '''
import runpy, site, sys
site.addsitedir(sys.argv.pop(1))
sys.path.insert(0, sys.argv.pop(1))
runpy.run_module('book_guard', run_name='__main__', alter_sys=True)
''';

/// A Wednesday in the middle of a month, on which nothing was read: it asks
/// pages, in the evening too.
final DateTime _day = DateTime(2026, 12, 16);

/// A home folder on [_day], without a page.
class LockHome {
  /// An empty one; [built] is the folder of `scripts/build_pc.sh`.
  new(this.built) {
    _key.writeAsStringSync('a key of the tests\n');
    files.dataFolder.createSync(recursive: true);
    _endMorning();
  }

  /// The folder of the Dart version.
  final String built;

  /// The folder.
  final Directory folder = Directory.systemTemp.createTempSync('book_nested');

  // In whole days, so the hour stays the real one.
  final int _daysBack = DateTime.now().difference(_day).inDays;

  File get _key => File('${folder.path}/hmac.key');

  /// What the lock reads and writes.
  late final pc.BookHome files = pc.BookHome.sandbox(
    '${folder.path}/book',
    keyFile: _key,
    clock: () => DateTime.now().subtract(Duration(days: _daysBack)),
  );

  /// Writes a signed morning down that is over. Without one, a lock that
  /// starts from 5:00 to 11:00 waits three minutes for it, longer than a case.
  void _endMorning() {
    final row = <String, Object?>{
      'date': files.clock().toIso8601String().substring(0, 10),
      'outcome': 'a test',
      'exempt_until': '2000-01-01T00:00:00+00:00',
    };
    final hmac = pc.LogIntegrity(keyFile: _key).sign(row);
    files.morningSession.writeAsStringSync(jsonEncode({...row, 'hmac': hmac}));
  }

  /// Nobody can read the key any more.
  void loseKey() => _key.deleteSync();

  /// Writes [pages] down, signed, as a summary that passed does.
  void read(int pages, {bool bonus = true}) {
    final now = files.clock().subtract(const Duration(minutes: 1));
    files.ledger.append(
      pc.Entry(
        id: 'session:$pages:$bonus',
        kind: pc.Kind.credit,
        day: now.toIso8601String().substring(0, 10),
        amount: pages,
        detail: {
          'ended_at': '${now.millisecondsSinceEpoch ~/ 1000}',
          if (bonus) 'bonus': '1',
        },
      ),
    );
  }

  late final String _site =
      Process.runSync('/usr/bin/python3', [
            '-c',
            'import site; print(site.getusersitepackages(), end="")',
          ]).stdout
          as String;

  /// Starts the lock on [display]. It gets nothing of this session, and no
  /// network: it must not ask the phone or the cloud of whoever runs it.
  Future<LockRun> start(Kind kind, String display, List<String> flags) async =>
      LockRun._(
        await Process.start(
          'unshare',
          [
            '--map-root-user', '--mount', '--net', //
            '${_tool.path}/src/own_world.sh', folder.path, _real, //
            // Not the `faketime` program: that one starts the lock as a child,
            // and a signal would end only the parent.
            'env', 'LD_PRELOAD=/usr/lib/faketime/libfaketime.so.1', //
            'FAKETIME=-${_daysBack}d', //
            ...switch (kind) {
              .python => [
                '/usr/bin/python3', '-c', _python, _site, _repo, //
              ],
              .dart => ['$built/book_guard'],
            },
            'lock', ...flags,
          ],
          includeParentEnvironment: false,
          environment: {
            'DISPLAY': display,
            'HOME': folder.path,
            'BOOK_GUARD_ROOT': '${folder.path}/book',
            'XDG_RUNTIME_DIR': folder.path,
            'GATELOCK_RUNTIME_DIR': folder.path,
            'LC_ALL': 'C.UTF-8',
            'PATH': '/usr/bin',
            'PYTHONDONTWRITEBYTECODE': '1',
            'FAKETIME_DONT_FAKE_MONOTONIC': '1',
          },
        ),
      );
}

/// A running lock, and what it has said.
class LockRun {
  new _(this._process) {
    for (final stream in [_process.stdout, _process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(said.add);
    }
    unawaited(_process.exitCode.then((code) => _code = code));
  }

  final Process _process;
  int? _code;

  /// All lines, of both streams.
  final List<String> said = [];

  /// The exit code, or minus the signal; null while it runs.
  int? get code => _code;

  /// Whether it runs.
  bool get runs => _code == null;

  /// Whether it ends within [limit].
  Future<bool> ends([Duration limit = const Duration(seconds: 20)]) =>
      becomes(() => !runs, limit: limit);

  /// Ends the program that holds the screen, as a crash does. The Python one
  /// is the command itself.
  Future<void> crash() async {
    final child = await Process.run('pgrep', [
      '-P', '${_process.pid}', '-f', 'book_guard_gate', //
    ]);
    final window = int.tryParse('${child.stdout}'.trim().split('\n').first);
    Process.killPid(window ?? _process.pid, ProcessSignal.sigkill);
  }

  /// Asks it to end.
  void stop([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}
