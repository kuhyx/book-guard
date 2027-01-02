/// `book_guard_gate [--production] [--evening] [--today DAY]`: the lock that
/// asks for the pages.
///
/// Only `book_guard lock` starts it, after its checks. The exit codes: 0 when
/// the lock is over, 10 when the evening was ended by hand, else it broke.
library;

import 'dart:io';

import 'package:book_guard_gate/src/gate_program.dart';
import 'package:book_guard_gate/src/lock_jobs.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:gatelock_window/gatelock_window.dart';

void main(List<String> arguments) {
  final errors = ErrorReporter(app: 'book-guard', repo: 'kuhyx/book-guard');
  runLock(errors, (run) {
    final day = arguments.indexOf('--today') + 1;
    final flags = (
      isReal: arguments.contains('--production'),
      isEvening: arguments.contains('--evening'),
      today: day == 0 ? null : arguments.elementAtOrNull(day),
    );
    final home = demoClock(
      BookHome.ofUser(warn: (line) => stderr.writeln('book-guard: $line')),
      flags.today,
    );
    return GateProgram(
      LockCheck(home, DayPools(warn: home.warn), isEvening: flags.isEvening),
      LockJobs.aside(flags.today),
      isDemo: !flags.isReal,
      screen: GtkXScreen(),
    ).run(run.show);
  });
}
