/// The units of systemd that do the slow work.
library;

import 'dart:async';
import 'dart:io';

import 'package:gatelock/gatelock.dart';

/// A job of its own, so that no photo waits for it.
enum Unit {
  /// Grades the summaries.
  grading('book-guard-grade.service'),

  /// Makes the index of a book file.
  indexing('book-guard-index.service'),

  /// Takes the rows of the other PCs.
  syncing('book-guard-sync.service');

  new(this.word);

  /// Its name.
  final String word;
}

/// Starts a unit, and does not wait for its end.
typedef Kick = Future<void> Function(Unit unit);

const _patience = Duration(seconds: 10);

/// The real one. In a sandbox it does nothing, as the unit is not its own.
Kick kickWith(
  GateLog warn, {
  Map<String, String>? environment,
}) => (unit) async {
  final names = environment ?? Platform.environment;
  if ((names['BOOK_GUARD_ROOT'] ?? '').isNotEmpty) {
    warn('sandbox: ${unit.word} not started; run its command by hand');
    return;
  }
  try {
    final done = await Process.run('systemctl', [
      '--user',
      'start',
      '--no-block',
      unit.word,
    ]).timeout(_patience);
    if (done.exitCode != 0) {
      warn('could not start ${unit.word}: ${done.stderr}');
    }
  } on TimeoutException {
    // Often systemd took the start all the same, and the next pass asks again.
    warn('systemd gave no answer to the start of ${unit.word}');
  } on ProcessException catch (error) {
    warn('no systemctl ($error); ${unit.word} not started');
  }
};
