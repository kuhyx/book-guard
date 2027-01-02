/// The parts of the program, put together once for each command.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:book_guard_pc/src/anchor.dart';
import 'package:book_guard_pc/src/app_requests.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_sources.dart';
import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/grader.dart';
import 'package:book_guard_pc/src/local_model.dart';
import 'package:book_guard_pc/src/lock/lock_program.dart';
import 'package:book_guard_pc/src/lookup.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/ocr.dart';
import 'package:book_guard_pc/src/photo_pass.dart';
import 'package:book_guard_pc/src/sync/ledger_sync.dart';
import 'package:book_guard_pc/src/sync/session.dart';
import 'package:book_guard_pc/src/toc.dart';
import 'package:book_guard_pc/src/units.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';

/// All that a command works with.
class Program {
  /// Creates it; a test passes what it fakes.
  new(
    this.home, {
    required this.emit,
    required this.complain,
    this.isSandbox = false,
    this.fetch = fetchPage,
    this.readLine = _noLine,
    this.waitForScreen = _waitForScreen,
    this.showLock = startLock,
    String? claude,
    DayPools? pools,
    Embed? embed,
    Notify? notify,
    Kick? kick,
    LedgerSync? ledgerSync,
  }) : pools = pools ?? DayPools(warn: home.warn),
       embed = embed ?? embedWith(home),
       notify = notify ?? notifyWith(home.warn),
       _kick = kick ?? kickWith(home.warn),
       _claude = Claude(home, program: claude ?? _claudeOfUser),
       ledgerSync =
           ledgerSync ??
           LedgerSync(
             home,
             SyncSession('$_userHome/.config', warn: home.warn),
             isSandbox: isSandbox,
           );

  static String? _noLine() => null;

  static Future<bool> _waitForScreen({Duration? limit}) =>
      waitForXServer(limit: limit);

  static String get _userHome => Platform.environment['HOME'] ?? '';

  static String get _claudeOfUser => '$_userHome/.local/bin/claude';

  /// The files and the clock.
  final BookHome home;

  /// Writes a line of output.
  final void Function(String line) emit;

  /// Writes a line of errors.
  final void Function(String line) complain;

  /// Whether the files are those of a demo or a test.
  final bool isSandbox;

  /// Gets a page of the web.
  final Fetch fetch;

  /// Reads a line that is typed; null at the end.
  final String? Function() readLine;

  /// Waits for the X server; false when it did not come in the time.
  final Future<bool> Function({Duration? limit}) waitForScreen;

  /// Shows the lock window.
  final ShowLock showLock;

  /// The free, sick and focus days.
  final DayPools pools;

  /// Makes the vectors of texts.
  final Embed embed;

  /// Shows a message on the desktop.
  final Notify notify;

  /// Takes the rows of the other PCs.
  final LedgerSync ledgerSync;

  final Kick _kick;
  final Claude _claude;
  late final _local = LocalModel(home.warn);
  late final _ocr = Ocr(warn: home.warn);

  /// Grades the summaries.
  late final grader = Grader(
    home,
    pools,
    claude: _claude,
    local: _local,
    findSpan: (isbn, session) async {
      final span = await home.findSpan(isbn, session, embed: embed);
      return (text: span.text, scores: span.scores, reason: span.reason);
    },
  );

  /// Answers the requests of the app.
  late final app = AppRequests(
    grader,
    lookup: Lookup(home, fetch: fetch),
    read: _ocr.read,
    kick: _kick,
  );

  /// Reads the photos.
  late final pass = PhotoPass(
    app,
    readers: (page: _ocr.read, barcode: _ocr.barcode, contents: _contents),
    embed: embed,
    notify: notify,
  );

  // Claude first; the local model when it cannot answer.
  Future<String> _contents(Uint8List jpeg) async {
    final images = [base64Encode(jpeg)];
    Map<String, Object?> answer;
    try {
      answer = await _claude.ask(tocSystem, tocPrompt, images: images);
    } on ModelUnavailable catch (error) {
      home.warn('Claude did not read the contents ($error); asking ollama');
      answer = await _local.ask(tocSystem, tocPrompt, images: images);
    }
    final text = answer['text'];
    return pythonTruthOf(text) ? pythonStrOf(text) : '';
  }
}

/// Runs the program; an error that nobody expected is reported and gives 1.
Future<int> runReporting(
  ErrorReporter errors,
  Future<int> Function() program,
) async {
  final done = Completer<int>();
  void fail(Object error, StackTrace stack) {
    errors.report('uncaught', error, stack);
    stderr.writeln('$error\n$stack');
    if (!done.isCompleted) done.complete(1);
  }

  unawaited(
    runZonedGuarded(() async {
      final code = await program();
      if (!done.isCompleted) done.complete(code);
    }, fail),
  );
  return await done.future;
}
