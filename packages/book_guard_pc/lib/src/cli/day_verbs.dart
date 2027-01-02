/// The commands of the day: read the photos, grade, and show where it stands.
library;

import 'dart:math';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/bonus.dart';
import 'package:book_guard_pc/src/book_files.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/cli/ask_text.dart';
import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/ebook_files.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/ebook_pictures.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/pictos.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/render.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:python_compat/arguments.dart';
import 'package:python_compat/python_compat.dart';

const _nothing = Arguments();

/// Reads the time of the option [name]. Throws a [UsageError].
Moment momentOf(String name, Object typed) =>
    Moment.tryParse('$typed') ??
    (throw UsageError(
      'argument $name: invalid fromisoformat value: '
      '${pythonReprOf('$typed')}',
    ));

/// Reads the day of the option [name]. Throws a [UsageError].
DateTime dayOf(String name, Object typed) =>
    parseDay('$typed') ??
    (throw UsageError(
      'argument $name: invalid fromisoformat value: '
      '${pythonReprOf('$typed')}',
    ));

/// Them.
extension DayVerbs on Program {
  /// By name.
  Map<String, Verb> get dayVerbs => {
    'process': (
      use: 'read new photos from the inbox',
      takes: const Arguments(options: {'--now': Option()}),
      run: _process,
    ),
    'index': (
      use: 'index book files dropped into Reading/books',
      takes: _nothing,
      run: (_) => _index(),
    ),
    'grade': (
      use: 'grade the summaries the app sent',
      takes: _nothing,
      run: (_) async {
        final answered = await app.gradeAll();
        home.warn(
          answered == null ? 'another grade run is going' : 'graded $answered',
        );
        return 0;
      },
    ),
    'ebook-map': (
      use: "the in-app reader's page map",
      takes: _nothing,
      run: (_) => _ebookMap(),
    ),
    'status': (
      use: 'show pace, sessions and what to do next',
      takes: const Arguments(
        options: {'--json': Option.flag(), '--at': Option()},
      ),
      run: _status,
    ),
    'quiz': (
      use: 'write the summary for a finished session',
      takes: const Arguments(
        options: {'--session': Option(), '--model': Option()},
      ),
      run: _quiz,
    ),
    'ask': (
      use: 'what any day asks: past, today, projected',
      takes: const Arguments(
        options: {
          '--date': Option(),
          '--week': Option.flag(),
          '--month': Option.flag(),
          '--simulate': Option(),
        },
      ),
      run: _ask,
    ),
    'regrant': (
      use: "grant the day's bonus to credits that now earn it",
      takes: const Arguments(options: {'--dry-run': Option.flag()}),
      run: _regrant,
    ),
  };

  Future<int> _process(Map<String, Object> values) async {
    final typed = values['--now'];
    final now = typed == null ? null : momentOf('--now', typed).at;
    if (now != null && !isSandbox) {
      complain('--now only works in a BOOK_GUARD_ROOT sandbox');
      return 2;
    }
    final (result, _) = await pass.run(now: now);
    emit(
      'read ${result.read.length}, duplicates ${result.duplicates}, '
      'deferred ${result.deferred.length}',
    );
    for (final record in result.read) {
      final detail = record.status == PhotoWord.ok
          ? 'page ${record.page ?? 'None'}'
          : record.reason;
      final shown = detail.isEmpty ? record.isbn ?? '' : detail;
      emit('  ${record.name}: ${record.kind} $shown');
    }
    return 0;
  }

  Future<int> _index() async {
    final List<String>? said;
    try {
      said = await home.indexBooks(embed: embed);
    } on EmbedderError catch (error) {
      // The book stays in the queue, and the next run goes on with it.
      home.warn('index failed: $error');
      complain('$error');
      return 1;
    }
    if (said == null) {
      emit('another index run is going; it picks up new files too');
      return 0;
    }
    said.forEach(emit);
    // With no new file too: the photo pass starts this run for pages that must
    // be matched by meaning.
    if (await home.refreshEbook(embed: embed)) {
      await home.publish(await home.snapshot(pools));
      emit('in-app reader: page map ready');
    }
    // After the map is out: to cut the pictures of a PDF takes a while.
    if (await home.servePictures()) {
      await home.publish(await home.snapshot(pools));
      emit('in-app reader: pictures ready');
    }
    if (said.isNotEmpty) {
      await notify('${Picto.book.glyph} ${Picto.ok.glyph}', 'emblem-ok');
    }
    return 0;
  }

  Future<int> _ebookMap() async {
    await home.refreshEbook(embed: embed);
    final book = home.ledger.load().books.lastOrNull;
    final found = book == null ? null : home.loadMap(book.isbn)?.map;
    if (book == null || found == null) {
      emit('No page map: attach the ebook and photograph 3+ pages of it.');
      return 1;
    }
    // How far each page is off is only for this command, so only in the file.
    final raw = pythonJsonDecodeBytes(
      home.ebookMap(book.isbn).readAsBytesSync(),
    );
    final (errors, slope) = switch (raw) {
      {'residuals': final List<Object?> errors, 'slope': final num slope} => (
        [for (final one in errors) (one! as num).toDouble()],
        slope.toDouble(),
      ),
      _ => (const <double>[], 0.0),
    };
    final squares = errors.fold<double>(0, (sum, one) => sum + one * one);
    final rms = errors.isEmpty ? 0.0 : sqrt(squares / errors.length);
    emit(
      '${book.label}: ${found.photos} photographed pages located, '
      '${pythonFixed(slope, 0)} characters a page, story ${found.start}-'
      '${found.end} of ${found.chars}',
    );
    emit('knots (offset -> page):');
    for (final (:offset, :page) in found.knots) {
      final shown = pythonFixed(page, 2).padLeft(7);
      emit('  ${'$offset'.padLeft(9)} -> $shown');
    }
    final list = errors.map(pythonFloat).join(', ');
    emit('leave-one-out error (pages): [$list], RMS ${pythonFixed(rms, 2)}');
    return 0;
  }

  Future<int> _status(Map<String, Object> values) async {
    final typed = values['--at'];
    final at = typed == null ? null : Moment.tryParse('$typed');
    if (typed != null && at == null) {
      complain('--at wants DAY [TIME], e.g. 2026-12-13 11:00:31 ($typed)');
      return 1;
    }
    final snap = await (at == null ? home : home.at(at.at)).snapshot(pools);
    if (values.containsKey('--json')) {
      emit(pythonJsonEncode(home.stateJson(snap), ascii: false, indent: 1));
      return 0;
    }
    if (at != null) {
      final here = '${at.at.toLocal()}'.substring(0, 19);
      final verdict = snap.verdict;
      emit(
        'at $here: ${verdict.locked ? 'locked' : 'not locked'} '
        '-- ${verdict.reason}',
      );
    }
    emit(snap.statusLines(recent: 12).join('\n'));
    return 0;
  }

  Future<int> _quiz(Map<String, Object> values) async {
    final wanted = values['--session'];
    final view = [
      for (final one in (await home.snapshot(pools)).awaitingQuiz)
        if (wanted == null || one.session.id == wanted) one,
    ].firstOrNull;
    if (view == null) {
      emit('Nothing waiting for a summary.');
      return 0;
    }
    emit('${view.book?.label ?? 'Unregistered book'}: ${sessionLine(view)}');
    emit('Summary (3-5 sentences; finish with an empty line):');
    final lines = <String>[];
    while (true) {
      final line = readLine();
      if (line == null || pythonStrip(line).isEmpty) break;
      lines.add(line);
    }
    try {
      final verdict = await grader.quiz(
        view,
        lines.join(' '),
        model: '${values['--model'] ?? defaultModel}',
      );
      emit('${verdict.passed ? 'PASSED' : 'FAILED'}: ${verdict.feedback}');
      return verdict.passed ? 0 : 1;
    } on ModelUnavailable catch (error) {
      home.warn('grader unavailable: $error');
      complain('Grader unavailable ($error); the session stays open.');
      return 1;
    }
  }

  Future<int> _ask(Map<String, Object> values) async {
    final today = Moment.local(home.clock()).localDay;
    final typed = values['--date'];
    final day = typed == null ? today : dayOf('--date', typed);
    final PaceSimulation? sim;
    try {
      final text = '${values['--simulate'] ?? ''}';
      sim = text.isEmpty ? null : parseSimulation(text, today);
    } on FormatException catch (error) {
      home.warn('--simulate: ${error.message}');
      return 2;
    }
    final rows = home.ledger.load();
    final off = await pools.around(day);
    final month = values.containsKey('--month');
    final many = month || values.containsKey('--week');
    final views = dayViews(
      PaceInputs(
        today: today,
        rules: readingRules,
        credits: rows.creditsByDay,
        freeDays: off.free,
        sickDays: off.sick,
        eased: rows.easedDays,
      ),
      month
          ? monthDays(monthStart(day))
          : many
          ? weekOf(day)
          : [day],
      sim: sim,
    );
    if (sim != null) emit(simulationLine(sim));
    for (final view in views) {
      final focus = await pools.focusName(view.day);
      emit(many ? view.row(focus) : view.detail(focus).join('\n'));
    }
    return 0;
  }

  Future<int> _regrant(Map<String, Object> values) async {
    final dry = values.containsKey('--dry-run');
    for (final grant in await home.regrant(pools, dryRun: dry)) {
      emit(
        '${dry ? 'would grant' : 'granted'} ${grant.day} '
        'bonus for ${grant.detail['grant_of']}',
      );
    }
    return 0;
  }
}
