/// Both versions of the lock on a real X server that nobody sees.
///
/// Usage: `scripts/verify_nested.sh [WORD]`; with a word, only the cases that
/// have it in their name.
///
/// A widget test cannot say that the lock holds the keyboard and the mouse, or
/// that one that dies gives them back. Each case starts the real program, with
/// a screen, a home folder, system files and a lock queue of its own, so the
/// screen and the pages of whoever runs it are never touched.
///
/// Nearly all of a case is a wait for a screen. So they run side by side, and
/// a case waits for nothing that cannot come: not for a lock that has ended,
/// and not for long once a check has failed.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/gate_window.dart' as pc;
import 'package:gatelock_window/nested.dart';

import 'src/gate_run.dart';

/// Longer than a lock needs to take back what it lost.
const _settle = Duration(seconds: 4);

/// How long a check waits, and how long it does after one that failed.
const (Duration, Duration) _patience = (
  Duration(seconds: 40),
  Duration(seconds: 1),
);

/// How many cases run at once.
final int _wide = max(2, min(12, Platform.numberOfProcessors ~/ 2));

class _Case {
  new(this.screen, this.home, this.shots);

  final HiddenScreen screen;
  final LockHome home;
  final Directory shots;
  final List<LockRun> runs = [];

  /// What it says. Cases run side by side, so each says it at its end.
  final List<String> said = [];
  int failed = 0;

  Future<LockRun> start(
    Kind kind, [
    List<String> flags = const ['--production'],
    String? display,
  ]) async {
    final run = await home.start(kind, display ?? screen.display, flags);
    runs.add(run);
    return run;
  }

  void check(String what, {required bool isTrue}) {
    said.add('  ${isTrue ? 'ok     ' : 'FAILED '} $what');
    if (!isTrue) failed++;
  }

  /// Whether [isTrue] comes; with [of], it comes only while that lock runs.
  Future<bool> comes(FutureOr<bool> Function() isTrue, {LockRun? of}) async {
    var came = false;
    await becomes(() async {
      // Asked first, so that the last look is after the end of the lock.
      final ended = !(of?.runs ?? true);
      came = await isTrue();
      return came || ended;
    }, limit: failed == 0 ? _patience.$1 : _patience.$2);
    return came;
  }

  Future<void> isLocked(LockRun run, [String when = 'at the start']) async {
    check(
      '$when: it covers the screen',
      isTrue: await comes(screen.isCovered, of: run),
    );
    check(
      '$when: it has the keys and the mouse',
      isTrue: await comes(() => screen.other.isHeld ?? false, of: run),
    );
    check(
      '$when: the consoles are off',
      isTrue: await comes(screen.consolesOff, of: run),
    );
    check('$when: it runs', isTrue: run.runs);
  }

  Future<void> isOpen({bool withConsoles = true}) async {
    check(
      'the keys and the mouse are free',
      isTrue: await comes(() => screen.other.isHeld == false),
    );
    check(
      'the screen is free',
      isTrue: await comes(() async => !await screen.isCovered()),
    );
    if (withConsoles) {
      check(
        'the consoles are back',
        isTrue: await comes(() async => !await screen.consolesOff()),
      );
    }
  }

  Future<void> endsWell(LockRun run, {int code = 0}) async {
    check('the lock ends', isTrue: await run.ends());
    check('its code is $code (${run.code})', isTrue: run.code == code);
    await isOpen();
  }

  Future<void> shot(String name) => Process.run('import', [
    '-display', screen.display, '-window', 'root', //
    '${shots.path}/$name.png',
  ]);
}

typedef _Body = Future<void> Function(_Case at, Kind kind);

const _evening = ['--production', '--evening'];

// The lock looks for photos every 30 s. A case that waits for two looks takes
// over a minute, so each waits for one.
const _look = Duration(seconds: 33);

Future<void> _onePage(_Case at, Kind kind) async {
  final run = await at.start(kind);
  await at.isLocked(run);
  at.home.read(1, bonus: false);
  await Future<void>.delayed(_look);
  await at.isLocked(run, 'after one page');
}

Future<void> _read(_Case at, Kind kind) async {
  final run = await at.start(kind);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}-lock');
  at.home.read(300);
  at.check(
    'the lock ends within its look',
    isTrue: await run.ends(const Duration(seconds: 45)),
  );
  await at.endsWell(run);
  for (final one in Kind.values) {
    for (final flags in [
      ['--production'],
      _evening,
    ]) {
      final next = await at.start(one, flags);
      at
        ..check('${one.name} $flags does not lock', isTrue: await next.ends())
        ..check('its code is 0 (${next.code})', isTrue: next.code == 0);
    }
  }
}

Future<void> _bonus(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}-evening');
  at.home.read(300, bonus: false);
  await Future<void>.delayed(const Duration(seconds: 8));
  await at.isLocked(run, 'with pages but no bonus');
  at.home.read(0);
  await at.endsWell(run);
}

// The window under the lock has the focus, so a lock that only holds the keys
// gets none of them.
Future<void> _typed(_Case at, Kind kind) async {
  final run = await at.start(kind);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  // From the summary over its button to the sentence.
  await Process.run(
    'xdotool',
    ['key', '--delay', '200', 'Tab', 'Tab'],
    environment: {'DISPLAY': at.screen.display},
  );
  await at.screen.type(pc.escapePhrase);
  await at.endsWell(run);
  at.check(
    'the skip is written down',
    isTrue: at.home.files.ledger.file.readAsStringSync().contains('escape:'),
  );
}

Future<void> _ended(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click((1108, 40));
  await at.endsWell(run, code: 10);
}

Future<void> _broken(_Case at, Kind kind) async {
  final ledger = at.home.files.ledger.file..writeAsStringSync('{"rows": [');
  for (final flags in [
    ['--production'],
    _evening,
  ]) {
    final run = await at.start(kind, flags);
    // No page could open such a lock, so the unit tries again instead.
    at
      ..check('$flags ends', isTrue: await run.ends())
      ..check('its code says so (${run.code})', isTrue: run.code == 1);
  }
  ledger.deleteSync();
  final run = await at.start(kind);
  await at.isLocked(run);
  ledger.writeAsStringSync('{"rows": [');
  await Future<void>.delayed(_look);
  await at.isLocked(run, 'when the ledger breaks');
}

// In the evening it looks at the ledger every few seconds.
Future<void> _mended(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  final ledger = at.home.files.ledger.file..writeAsStringSync('{"rows": [');
  await Future<void>.delayed(const Duration(seconds: 8));
  await at.isLocked(run, 'when the ledger breaks');
  ledger.deleteSync();
  at.home.read(300);
  await at.endsWell(run);
}

Future<void> _noKey(_Case at, Kind kind) async {
  at.home.loseKey();
  final day = await at.start(kind);
  at
    ..check('by day it does not lock', isTrue: await day.ends())
    ..check('its code is 0 (${day.code})', isTrue: day.code == 0);
  final run = await at.start(kind, _evening);
  await at.isLocked(run, 'in the evening');
}

// No server takes this number, as another case may do with a free one.
const _noDisplay = ':9999';

Future<void> _noScreen(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening, _noDisplay);
  at
    ..check('it ends', isTrue: await run.ends(const Duration(seconds: 30)))
    ..check('its code is 3 (${run.code})', isTrue: run.code == 3);
}

Future<void> _crash(_Case at, Kind kind) async {
  final run = await at.start(kind);
  await at.isLocked(run);
  await run.crash();
  at
    ..check('the lock ends', isTrue: await run.ends())
    ..check('its code says so (${run.code})', isTrue: run.code != 0);
  await at.isOpen(withConsoles: false);
  final next = await at.start(kind.twin);
  await at.isLocked(next, 'at the next tick');
  next.stop();
  at.check('the next one ends', isTrue: await next.ends());
  await at.isOpen();
}

Future<void> _stopped(_Case at, Kind kind) async {
  final run = await at.start(kind);
  await at.isLocked(run);
  run.stop();
  at.check('the lock ends', isTrue: await run.ends());
  await at.isOpen();
}

Future<void> _busy(_Case at, Kind kind) async {
  at.screen.other.take();
  final run = await at.start(kind);
  at.check(
    'it covers the screen',
    isTrue: await at.comes(at.screen.isCovered, of: run),
  );
  await Future<void>.delayed(_settle);
  at.screen.other.letGo();
  await at.isLocked(run, 'when the keys are free');
}

Future<void> _demo(_Case at, Kind kind) async {
  final run = await at.start(kind, const []);
  at.check(
    'it covers the screen',
    isTrue: await at.comes(at.screen.isCovered, of: run),
  );
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}-demo');
  at.check('the consoles stay', isTrue: !await at.screen.consolesOff());
  await at.screen.click((1330, 24));
  await at.endsWell(run);
  final long = run.said.where((line) => line.contains('too tall'));
  at.check('all of it fits (${long.join(' ')})', isTrue: long.isEmpty);
}

/// Says what broke a case off, apart from its checks.
void warn(String why) => stderr.writeln(why);

const List<(String, _Body, List<Kind>)> _cases = [
  // The longest ones come first, as the whole takes at least as long as they.
  ('broken: a ledger that cannot be read keeps it', _broken, Kind.values),
  ('read: enough pages open it', _read, Kind.values),
  ('one page: that is not enough', _onePage, Kind.values),
  ('mended: a ledger that is good again opens it', _mended, Kind.values),
  ('bonus: in the evening only the bonus opens it', _bonus, Kind.values),
  ('no screen: in the evening code 3', _noScreen, Kind.values),
  ('crash: a dead lock frees all, the next tick locks', _crash, Kind.values),
  ('typed: the sentence of a skip opens it', _typed, [Kind.dart]),
  ('ended: the evening can be ended, code 10', _ended, Kind.values),
  ('no key: by day no lock, in the evening one', _noKey, Kind.values),
  ('stopped: a stopped lock frees all', _stopped, Kind.values),
  ('busy: another program has the keys', _busy, Kind.values),
  ('demo: 1366 x 768 and its way out', _demo, [Kind.dart]),
];

/// Runs a case, and says how it went. Whether it holds.
Future<bool> _run(String title, _Body body, Kind kind, String built) async {
  final spent = Stopwatch()..start();
  final screen = title.contains(' demo')
      ? await HiddenScreen.start(width: 1366, height: 768)
      : await HiddenScreen.start();
  final shots = Directory('${Directory.systemTemp.path}/book_guard_nested')
    ..createSync();
  final at = _Case(screen, LockHome(built), shots);
  try {
    await body(at, kind);
  } on Object catch (error, trace) {
    // The other cases go on.
    warn('$title broke off: $error\n$trace');
    at.check('it goes through', isTrue: false);
  } finally {
    for (final run in at.runs) {
      if (run.runs) run.stop();
      await run.ends();
    }
    await screen.stop();
    at.home.folder.deleteSync(recursive: true);
  }
  stdout.writeln('$title (${spent.elapsed.inSeconds} s)');
  at.said.forEach(stdout.writeln);
  if (at.failed > 0) {
    for (final run in at.runs) {
      run.said.take(40).forEach(stdout.writeln);
    }
  }
  return at.failed == 0;
}

Future<void> main(List<String> args) async {
  final [built, ...words] = args;
  final left = [
    for (final (name, body, kinds) in _cases)
      for (final kind in kinds)
        if (words.every('${kind.name} $name'.contains))
          (title: '${kind.name} $name', body: body, kind: kind),
  ];
  final ran = left.length;
  var bad = 0;
  Future<void> work() async {
    while (left.isNotEmpty) {
      final (:title, :body, :kind) = left.removeAt(0);
      if (!await _run(title, body, kind, built)) bad++;
    }
  }

  await Future.wait([for (var i = 0; i < _wide; i++) work()]);
  stdout.writeln(bad == 0 ? 'all $ran cases hold' : '$bad of $ran cases fail');
  // A word that fits no case is a mistake too.
  exit(bad == 0 && ran > 0 ? 0 : 1);
}
