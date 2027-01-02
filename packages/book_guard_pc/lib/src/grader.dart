/// Grades a summary and records the verdict.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/claude_outage.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/grader_waits.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/local_model.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/prompt.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/summaries.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/votes.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// A shorter summary fails without a grader.
const minSummaryChars = 150;

/// What a second summary of a credited session is told.
const alreadyCredited = 'This session was already credited.';

/// The stretch of the book that a session covers; `text` is empty if it was not
/// found, and `reason` says why.
typedef Span = ({String text, List<double> scores, String reason});

/// Finds it in the file of the book [isbn].
typedef SpanFinder = Future<Span> Function(String isbn, Session session);

/// Grades for one book-guard.
class Grader {
  /// Creates it.
  const new(
    this.home,
    this.pools, {
    required this.claude,
    required this.local,
    required this.findSpan,
  });

  /// Whose sessions.
  final BookHome home;

  /// The free, sick and focus days.
  final DayPools pools;

  /// Asked first.
  final Claude claude;

  /// Asked when Claude does not answer.
  final LocalModel local;

  /// The text of the book.
  final SpanFinder findSpan;

  /// The verdict on [summary]. If Claude does not answer, each vote is cast
  /// again on the local model, so none mixes the two. Throws
  /// [ModelUnavailable] when neither answers.
  Future<Verdict> grade(
    Book? book,
    Session session,
    String summary, {
    String model = defaultModel,
    GradeContext context = const GradeContext(),
    Duration patience = localTimeout,
  }) async {
    if (!_longEnough(summary)) {
      return const Verdict(
        passed: false,
        feedback: 'Write at least $minSummaryChars characters (3-5 sentences).',
      );
    }
    final prompt = gradePrompt(book, session, summary, context);
    final hasText = context.span.isNotEmpty;
    var (who, lone) = ('claude:$model', false);
    List<Map<String, Object?>> answers;
    try {
      if (_knownOut) {
        throw const ModelUnavailable('Claude is out until its reset');
      }
      answers = await claudeVotes(claude, prompt, model);
    } on ModelUnavailable catch (error) {
      home.warn('Claude did not grade ($error); asking $localModel');
      (who, lone) = ('local:$localModel', !hasText);
      final plain = session.estimated || context.checklist.isNotEmpty;
      answers = await _localVotes(
        plain ? prompt : prompt + localReminder(hasText: hasText),
        patience,
      );
    }
    final source = [
      context.span,
      for (final photo in session.evidence) photo.text,
    ].join('\n');
    final votes = [for (final answer in answers) voteOf(answer, source)];
    final said = [for (final vote in votes) vote.passed];
    final passed = tally(said, unanimousFail: lone);
    final winners = votes.where((vote) => vote.passed == passed);
    return winners
        .firstWhere(
          (vote) => vote.feedback.isNotEmpty,
          orElse: () => winners.first,
        )
        .by(who, said);
  }

  // A usage limit with a known end: to ask Claude now only costs time.
  bool get _knownOut => home.outage()?.until != null;

  // One after another, as the card holds one copy of the model.
  Future<List<Map<String, Object?>>> _localVotes(
    String prompt,
    Duration patience,
  ) async {
    final answers = [
      for (var vote = 0; vote < graderVotes; vote++)
        await local.ask(graderSystem, prompt, patience: patience),
    ];
    // Nothing waits for Claude any more, so the app stops saying so.
    if (!_knownOut) home.claudeOk();
    return answers;
  }

  /// Grades [summary] and records the verdict.
  ///
  /// Throws [ModelUnavailable] while no grader answers, for as long as
  /// [graderGrace]; then the summary counts without a grade.
  Future<Verdict> quiz(
    SessionView view,
    String summary, {
    String model = defaultModel,
  }) async {
    final verdict = await _gradeOrWait(view, summary, model);
    final row = await exclusive(home.dataFolder, () async {
      final row = await home.recordVerdict(
        view.book,
        view.session,
        verdict,
        summary,
        pools,
      );
      if (row != null) home.saveSummary(row.id, summary);
      return row;
    });
    if (row == null) {
      return const Verdict(passed: false, feedback: alreadyCredited);
    }
    await home.publish(await home.snapshot(pools));
    return verdict.passed ? verdict : _told(verdict);
  }

  Future<Verdict> _gradeOrWait(
    SessionView view,
    String summary,
    String model,
  ) async {
    final id = view.session.id;
    final span = await findSpan(view.book?.isbn ?? '', view.session);
    home.warn('grading $id: book text ${span.reason}');
    if (_longEnough(summary)) await home.startWait(id);
    Verdict verdict;
    try {
      verdict = await grade(
        view.book,
        view.session,
        summary,
        model: model,
        context: GradeContext(span: span.text, checklist: _missingBefore(view)),
        patience: leash(home.waitLeft(id)),
      );
    } on ModelUnavailable {
      if (await home.startWait(id) > Duration.zero) rethrow;
      home.warn('no grader past the grace: $id is credited without a grade');
      verdict = Verdict(
        passed: true,
        feedback:
            'No grader answered for over ${graderGrace.inMinutes} minutes, so '
            'this summary is credited without grading.',
        ungraded: true,
      );
    }
    await home.stopWait(id);
    return verdict;
  }
}

bool _longEnough(String summary) =>
    pythonStrip(summary).runes.length >= minSummaryChars;

List<String> _missingBefore(SessionView view) => [
  for (final line in (view.lastVerdict?.detail['missing'] ?? '').split('\n'))
    if (line.isNotEmpty) line,
];

// A fail as the reader hears it: what to add, and that they may.
Verdict _told(Verdict verdict) => Verdict(
  passed: false,
  feedback: [
    verdict.feedback,
    if (verdict.missing.isNotEmpty)
      'To be accepted, add: ${verdict.missing.join('; ')}.',
    'Rewrite the summary and send it again.',
  ].join(' '),
  missing: verdict.missing,
);
