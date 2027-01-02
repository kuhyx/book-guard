/// Two sandboxes with the same files: one for Python, one for Dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:focus_project/focus_project.dart';
import 'package:freedays/freedays.dart';
import 'package:sickdays/sickdays.dart';
import 'package:test/test.dart';

import 'twin.dart';

/// Runs steps here and in Python, and compares what they leave.
class Steps {
  /// Makes the sandboxes, and removes them after the test.
  new() : folder = Directory.systemTemp.createTempSync('book_guard_steps') {
    addTearDown(() => folder.deleteSync(recursive: true));
    key.writeAsStringSync('a key for tests');
    for (final root in [ours, theirs]) {
      Directory('$root/home').createSync(recursive: true);
    }
  }

  /// Holds both.
  final Directory folder;

  /// The time of the step.
  late DateTime now;

  final List<Map<String, Object?>> _steps = [];
  final List<Object?> _said = [];

  /// What the step that runs was given.
  Map<String, Object?> get last => _steps.last;

  /// The key of both.
  File get key => File('${folder.path}/key');

  /// The sandbox of Dart.
  String get ours => '${folder.path}/dart';

  /// The sandbox of Python.
  String get theirs => '${folder.path}/python';

  /// The one of Dart, with the clock of the step.
  late final BookHome home = BookHome.sandbox(
    ours,
    keyFile: key,
    clock: () => now,
    warn: (_) {},
  );

  /// Pools without a day in them.
  late final DayPools pools = DayPools(
    free: FreeDays(
      directory: Directory('$ours/home/freedays'),
      log: (_) {},
      isSickDay: (_) async => false,
    ),
    sick: SickDays(
      directory: Directory('$ours/home/sickdays'),
      log: (_) {},
      isFreeDay: (_) async => false,
    ),
    focus: FocusProjects(
      directory: Directory('$ours/home/focus'),
      keyFile: key,
      log: (_) {},
    ),
    warn: (_) {},
  );

  /// Puts a file with the JSON of [value] into both.
  void put(String name, Object? value) => putText(name, jsonEncode(value));

  /// Puts a file with [text] into both. Python runs later than Dart, so it
  /// gets the file as a step: the steps before must not see it.
  void putText(String name, String text) {
    File('$ours/$name')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
    _steps.add({
      'do': 'put',
      'name': name,
      'text': text,
      'now': DateTime.utc(2026).toIso8601String(),
    });
    _said.add(null);
  }

  /// Runs [here] at [now]; Python does [name] with [args] later.
  Future<void> step(
    String name,
    Map<String, Object?> args,
    Future<Object?> Function() here,
  ) async {
    _steps.add({...args, 'do': name, 'now': now.toUtc().toIso8601String()});
    _said.add(await here());
  }

  /// Lets Python do the same, and compares the answers and [files]. Gives the
  /// answers, without the files that were put.
  Future<List<Object?>> compare(List<String> files) async {
    final answers =
        (await askPython(
              'steps_twin.py',
              {'root': theirs, 'key': key.path, 'steps': _steps},
              environment: {
                'HOME': '$theirs/home',
                'PYTHONUSERBASE': '${Platform.environment['HOME']}/.local',
                'FOCUS_PROJECT_KEY': key.path,
              },
            ))!
            as List;
    expect(answers.length, _said.length);
    for (final (at, answer) in answers.indexed) {
      expect(_said[at], answer, reason: 'step $at: ${_steps[at]}');
    }
    for (final name in files) {
      String of(String root) => File('$root/$name').readAsStringSync();
      expect(of(ours), of(theirs), reason: name);
    }
    return [
      for (final (at, one) in _said.indexed)
        if (_steps[at]['do'] != 'put') one,
    ];
  }
}
