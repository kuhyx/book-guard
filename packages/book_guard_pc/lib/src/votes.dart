/// Three answers of a grader, and what they come to.
library;

import 'dart:async';

import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/prompt.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:python_compat/python_compat.dart';

/// One answer of Claude is noisy: the same summary passed twice and failed
/// once.
const graderVotes = 3;

// Fewer letters than this quote nothing.
const _shortestQuote = 8;

final _sign = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Asks Claude [graderVotes] times at once. The first failure ends the other
/// calls and is thrown, as a [ModelUnavailable].
Future<List<Map<String, Object?>>> claudeVotes(
  Claude claude,
  String prompt,
  String model,
) async {
  final stop = Completer<void>();
  ModelUnavailable? failure;
  Future<Map<String, Object?>?> one() async {
    try {
      return await claude.ask(
        graderSystem,
        prompt,
        model: model,
        stop: stop.future,
      );
    } on ModelUnavailable catch (error) {
      failure ??= error;
      if (!stop.isCompleted) stop.complete();
      return null;
    }
  }

  final answers = await Future.wait([
    for (var vote = 0; vote < graderVotes; vote++) one(),
  ]);
  if (failure case final error?) throw error;
  return [...answers.nonNulls];
}

// A quote lives through the spaces of OCR this way.
String _letters(String text) =>
    _sign.allMatches(text.toLowerCase()).map((match) => match[0]).join();

/// The verdict of the two flags of a local [answer]; null without them.
///
/// It failed real summaries as "too vague", and set `contradicts` for what the
/// photos did not show. So it counts only by its flag for another book or part,
/// and by a contradiction that quotes [source], the text it was shown.
bool? flaggedPass(Map<String, Object?> answer, String source) {
  final topic = answer.containsKey('off_topic')
      ? answer['off_topic']
      : answer['other_book'];
  if (topic is! bool || !answer.containsKey('contradicts')) return null;
  final said = answer['contradicts'];
  final quote = _letters(pythonTruthOf(said) ? pythonStrOf(said) : '');
  final proven =
      quote.length >= _shortestQuote && _letters(source).contains(quote);
  return !topic && !proven;
}

/// One answer as a verdict; a pass names nothing that is missing.
Verdict voteOf(Map<String, Object?> answer, String source) {
  final said = answer['passed'] == true;
  final passed = flaggedPass(answer, source) ?? said;
  final feedback = answer['feedback'];
  final missing = answer['missing'];
  return Verdict(
    passed: passed,
    // If the flags overrule it, its words argue for the side that lost.
    feedback: passed == said && pythonTruthOf(feedback)
        ? pythonStrOf(feedback)
        : '',
    missing: [
      if (!passed && missing is List)
        for (final item in missing)
          if (pythonStrip(pythonStrOf(item)) case final text
              when text.isNotEmpty)
            text,
    ].take(maxMissing).toList(),
  );
}

/// The majority of [votes]; with [unanimousFail] one pass is enough, as the
/// local model with two photos only guesses at "another book".
bool tally(List<bool> votes, {required bool unanimousFail}) {
  final passes = votes.where((vote) => vote).length;
  return unanimousFail ? passes > 0 : passes * 2 > votes.length;
}
