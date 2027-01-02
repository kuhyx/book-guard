/// The command line: the same words give the same output, exit code and files
/// in Dart and in Python.
library;

import 'dart:io';

import 'package:book_guard_pc/src/cli/book_verbs.dart';
import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/day_verbs.dart';
import 'package:book_guard_pc/src/cli/hand_verbs.dart';
import 'package:book_guard_pc/src/cli/lock_verb.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:test/test.dart';

import 'reader.dart';
import 'steps.dart';
import 'words.dart';

void main() {
  late Steps both;
  late List<String> out;

  /// Runs the command line [argv] in both.
  Future<void> run(List<String> argv) =>
      both.step('cli', {'argv': argv}, () async {
        out = [];
        final program = Program(
          both.home,
          isSandbox: true,
          emit: out.add,
          complain: (_) {},
          pools: both.pools,
          embed: wordVectors,
          fetch: (_) async => throw const SocketException('no web in a test'),
          notify: (_, _) async {},
          kick: (_) async {},
          showLock: (_) async => throw StateError('no lock in this test'),
        );
        final code = await CommandLine(
          {
            ...program.bookVerbs,
            ...program.dayVerbs,
            ...program.handVerbs,
            ...program.lockVerb,
          },
          emit: out.add,
          complain: (_) {},
        ).start(argv);
        return [
          code,
          [for (final line in out) '$line\n'].join(),
        ];
      });

  setUp(() => both = Steps());

  test('a reader without a book', () async {
    both.now = DateTime.utc(2026, 12, 11, 7);
    for (final argv in [
      ['status'],
      ['status', '--json'],
      ['pages', '12'],
      ['switch', readerIsbn],
      ['library'],
      ['ask'],
      ['regrant'],
      ['backfill-inclusive'],
      ['attach', 'none.txt'],
      ['quiz'],
      ['index'],
      ['ebook-map'],
    ]) {
      await run(argv);
    }
    await both.compare([]);
  });

  test('wrong words give 2 and change nothing', () async {
    both.now = DateTime.utc(2026, 12, 11, 7);
    for (final argv in <List<String>>[
      [],
      ['nothing'],
      ['status', 'more'],
      ['pages'],
      ['pages', 'many'],
      ['ask', '--week', '--month'],
      ['ask', '--date', '2026-13-01'],
      ['accept', 'session:x'],
      ['retime', 'session:x', '--start', 'noon', '--reason', 'why'],
      ['start', '--page', '3', '--reason', 'why'],
      ['lock', '--today', 'today'],
      ['lock', '--production', '--today', '2026-12-11'],
    ]) {
      await run(argv);
    }
    final said = await both.compare([]);
    for (final one in said) {
      expect((one! as List).first, 2);
    }
  });

  test('a day of reading', () async {
    final [slow, fast] = await seedReader(both);
    for (final argv in [
      ['status'],
      ['status', '--json'],
      ['status', '--at', '2026-12-11', '23:00:31'],
      ['status', '--at', '2026-12-14T12:00:00'],
      ['pages', '48'],
      ['library'],
      ['library', readerIsbn],
      ['library', '9788382220773'],
      ['ask'],
      ['ask', '--date', '2026-12-20'],
      ['ask', '--week'],
      ['ask', '--month'],
      ['ask', '--month', '--simulate', '20'],
      ['ask', '--date', '2026-11-03'],
      ['retime', slow, '--start', '2026-12-11T07:55:00+00:00', '--reason', 'x'],
      ['retime', 'session:no', '--start', '2026-12-11T07:55', '--reason', 'x'],
      ['accept', fast, '--reason', 'why'],
      ['accept', fast, '--reason', 'why', '--ignore-floor'],
      ['accept', slow, '--reason', 'why'],
      ['accept', slow, '--reason', 'again'],
      ['start', '--page', '35', '--at', '2026-12-11T09:50Z', '--reason', 'x'],
      ['regrant', '--dry-run'],
      ['regrant'],
      ['backfill-inclusive', '--dry-run'],
      ['switch', readerIsbn],
      ['status'],
      ['status', '--json'],
      ['library'],
    ]) {
      both.now = both.now.add(const Duration(seconds: 20));
      await run(argv);
    }
    await both.compare(['data/ledger.json', 'Reading/NEXT.txt']);
  });
}
