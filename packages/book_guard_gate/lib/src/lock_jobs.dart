/// The slow work of the lock.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:book_guard_pc/gate_window.dart';

/// What the lock says about a summary: the topics that it lacks.
typedef Graded = ({bool passed, List<String> missing});

/// The work. A test passes its own.
class LockJobs {
  /// Creates it.
  const new({required this.readPhotos, required this.grade});

  /// The real work, each piece in an isolate of its own: to read a photo or
  /// match a page takes seconds, and the lock must not stand still for it.
  /// [today] is the day of a demo.
  new aside(String? today)
    : this(
        readPhotos: () => Isolate.run(() => _readPhotos(today)),
        grade: (session, text) =>
            Isolate.run(() => _grade(today, session, text)),
      );

  /// Reads the new photos and answers the app.
  final Future<void> Function() readPhotos;

  /// Grades a summary of the session with this id, and writes it down.
  final Future<Graded> Function(String session, String text) grade;
}

Program _program(String? today) => Program(
  demoClock(
    BookHome.ofUser(warn: (line) => stderr.writeln('book-guard: $line')),
    today,
  ),
  isSandbox: (Platform.environment['BOOK_GUARD_ROOT'] ?? '').isNotEmpty,
  emit: stdout.writeln,
  complain: stderr.writeln,
);

Future<void> _readPhotos(String? today) async {
  // The next look is near, and a summary can be sent in between.
  await _program(today).pass.run(settle: false);
}

Future<Graded> _grade(String? today, String session, String text) async {
  final program = _program(today);
  final snap = await program.home.snapshot(program.pools);
  final view = snap.awaitingQuiz.firstWhere((one) => one.session.id == session);
  final verdict = await program.grader.quiz(view, text);
  return (passed: verdict.passed, missing: verdict.missing);
}
