/// `book-guard`: the reading on this PC.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/cli/book_verbs.dart';
import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/day_verbs.dart';
import 'package:book_guard_pc/src/cli/hand_verbs.dart';
import 'package:book_guard_pc/src/cli/link_verbs.dart';
import 'package:book_guard_pc/src/cli/lock_verb.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:gatelock/gatelock.dart';

Future<void> main(List<String> arguments) async {
  final errors = ErrorReporter(app: 'book-guard', repo: 'kuhyx/book-guard');
  final code = await runReporting(errors, () {
    final program = Program(
      BookHome.ofUser(warn: (line) => stderr.writeln('book-guard: $line')),
      isSandbox: (Platform.environment['BOOK_GUARD_ROOT'] ?? '').isNotEmpty,
      emit: stdout.writeln,
      complain: stderr.writeln,
      readLine: () => stdin.readLineSync(encoding: utf8),
    );
    return CommandLine(
      {
        ...program.bookVerbs,
        ...program.dayVerbs,
        ...program.handVerbs,
        ...program.linkVerbs,
        ...program.lockVerb,
      },
      emit: program.emit,
      complain: program.complain,
    ).start(arguments);
  });
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
