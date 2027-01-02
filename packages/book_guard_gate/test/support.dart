/// A lock without a screen, a model or a home of its own.
library;

import 'dart:async';
import 'dart:io';

import 'package:book_guard_gate/src/lock_jobs.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_project/focus_project.dart';
import 'package:freedays/freedays.dart';
import 'package:sickdays/sickdays.dart';

/// 2027-01-13 at 15:45, a Wednesday: after the 11:00 of the day.
final DateTime kNow = DateTime(2027, 1, 13, 15, 45);

/// The day of [kNow].
const kToday = '2027-01-13';

/// A monitor of this size at [left].
Monitor monitorOf(int width, int height, {int left = 0}) => (
  name: '$width',
  area: (left: left, top: 0, width: width, height: height),
  primary: left == 0,
);

/// Says yes to all.
class FakeScreen implements XScreen {
  /// The monitors.
  List<Monitor> on = [monitorOf(1366, 768)];

  /// What was asked, in order.
  final asked = <String>[];

  /// Whether the lock has the keys and the mouse.
  bool held = false;

  @override
  List<Monitor>? monitors() => on;

  @override
  void cover({required bool raise}) => asked.add('cover');

  @override
  void raise() => asked.add('raise');

  @override
  bool grab() {
    asked.add('grab');
    return held = true;
  }

  @override
  void ungrab() {
    asked.add('ungrab');
    held = false;
  }

  @override
  void focus() => asked.add('focus');

  @override
  List<String> raisePrompts() => const [];

  @override
  void corner(Area area) => asked.add('corner');

  @override
  void hide() => asked.add('hide');
}

/// The consoles, which only write down what was asked.
VtSwitch quietVt(List<String> asked) => VtSwitch(
  run: (program, args) async {
    asked.add(program);
    return 'options:       srvrkeys:none\n';
  },
  devices: () => 'keyboard',
  warn: asked.add,
);

/// The home folder of one test.
class GateBench {
  /// A home where nothing was read.
  new({this.isEvening = false}) {
    _key.writeAsStringSync('a key for tests');
    addTearDown(() => _root.deleteSync(recursive: true));
  }

  final Directory _root = Directory.systemTemp.createTempSync('book_gate');

  /// Whether the lock is that of the evening.
  final bool isEvening;

  File get _key => File('${_root.path}/key');

  /// What was warned of.
  final warnings = <String>[];

  /// How many times the photos were read.
  int looks = 0;

  /// What the grader does.
  Future<Graded> Function(String session, String text) grade = (_, _) async =>
      throw StateError('not asked');

  /// What a look for photos does.
  FutureOr<void> Function() onLook = () {};

  /// The folder of the claims.
  late final Directory runtime = Directory('${_root.path}/run')..createSync();

  /// The files.
  late final BookHome home = BookHome.sandbox(
    '${_root.path}/home',
    clock: () => kNow,
    warn: warnings.add,
    keyFile: _key,
  );

  /// The rules.
  late final LockCheck check = LockCheck(
    home,
    DayPools(
      free: FreeDays(
        directory: Directory('${_root.path}/freedays'),
        log: warnings.add,
        isSickDay: (_) async => false,
      ),
      sick: SickDays(
        directory: Directory('${_root.path}/sickdays'),
        log: warnings.add,
        isFreeDay: (_) async => false,
      ),
      focus: FocusProjects(
        directory: Directory('${_root.path}/focus'),
        keyFile: _key,
        log: warnings.add,
      ),
      warn: warnings.add,
    ),
    isEvening: isEvening,
  );

  /// The slow work.
  late final LockJobs jobs = LockJobs(
    readPhotos: () async {
      looks++;
      await onLook();
    },
    grade: (session, text) => grade(session, text),
  );

  /// Writes a row for [pages] that were read today.
  void credit(int pages, {String id = 'session:one', bool bonus = true}) =>
      home.ledger.append(
        Entry(
          id: id,
          kind: Kind.credit,
          day: kToday,
          amount: pages,
          detail: {
            'ended_at': '${kNow.millisecondsSinceEpoch ~/ 1000 - 3600}',
            if (bonus) 'bonus': '1',
          },
        ),
      );

  /// Nobody can read the ledger any more.
  void breakLedger() => home.ledger.file
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('{"rows": [');

  /// A book, and [count] sessions of it that wait for a summary.
  void seedSessions(int count) {
    home.dataFolder.createSync(recursive: true);
    home.ledger.append(
      Entry(
        id: 'book:9788382220773',
        kind: Kind.book,
        day: kToday,
        detail: {
          'isbn': '9788382220773',
          'title': 'A book with a title that is long enough for two lines',
          'author': 'An Author With Three Names',
          'pages': '912',
        },
      ),
    );
    final photos = <String, PhotoRecord>{};
    for (var at = 0; at < 2 * count; at++) {
      final sha = '$at'.padLeft(64, '0');
      final taken = kNow
          .subtract(Duration(hours: 2 * count - at))
          .toUtc()
          .toIso8601String();
      photos[sha] = PhotoRecord(
        sha: sha,
        name: '$at.jpg',
        takenAt: taken,
        uploadedAt: taken,
        kind: 'page',
        page: 101 + 7 * at,
      );
    }
    home.savePhotos(photos);
  }
}

/// Loads the fonts that the lock has on the PC, as the sizes depend on them.
Future<void> loadFonts() async {
  for (final family in ['Arial', 'DejaVu Sans', 'DejaVu Sans Mono']) {
    final found = Process.runSync('fc-match', ['-f', '%{file}', family]);
    final bytes = File(found.stdout as String).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.syncValue(ByteData.sublistView(bytes)))).load();
  }
}
