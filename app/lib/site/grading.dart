/// The grading prompt for the visitor's own chatbot, and reading its answer.
/// The rules are book_guard/_prompt.py and _prompt_parts.py.
library;

import 'dart:convert';

/// Shortest summary that is graded (`_grading.MIN_SUMMARY_CHARS`).
const minSummaryChars = 150;

/// What the visitor pastes into a chat of their own.
String gradingPrompt({
  required String book,
  required int startPage,
  required int endPage,
  required String summary,
  List<String> checklist = const [],
}) {
  const role =
      'You check whether a person really read a stretch of a printed book, '
      'from their own short summary. You are fair but not gullible. You answer '
      'with one JSON object and nothing else.';
  const unseen =
      'You were shown at most the first and last page, not the whole stretch. '
      'Anything you cannot check is NEVER a reason to fail, and your own '
      'memory of the book is not evidence against the reader.';
  const reply =
      'Answer ONLY with JSON: {"passed": true|false, "feedback": "<one or two '
      'sentences addressed to the reader>", "missing": ["<topic>", ...]}';
  final bar = checklist.isEmpty
      ? 'PASS unless the summary is plainly about another book or subject, or '
            'clearly contradicts an attached page. Never fail it for leaving '
            'things out, being broad, typos, tone or language.'
      : 'This is a rewrite. It was asked to also cover: '
            '${checklist.join('; ')}. PASS if it now touches on these.';
  final out = StringBuffer()
    ..writeln(role)
    ..writeln()
    ..writeln('Book: $book.')
    ..writeln(
      'The reader read pages $startPage-$endPage '
      '(${endPage - startPage + 1} pages).',
    )
    ..writeln('They may attach photos of the first and last page to this chat.')
    ..writeln("--- the reader's summary of what they read ---")
    ..writeln(summary.trim())
    ..writeln('---')
    ..writeln(unseen)
    ..writeln(bar)
    ..writeln(
      'On a FAIL, list in "missing" 1-3 topics of these pages a summary would '
      'be about, never the answer itself.',
    )
    ..write(reply);
  return '$out';
}

/// A pasted verdict.
typedef Verdict = ({bool passed, String feedback, List<String> missing});

/// The verdict in [answer] (code fences and chat around it are fine), or null.
Verdict? parseVerdict(String answer) {
  final from = answer.indexOf('{');
  final to = answer.lastIndexOf('}');
  if (from < 0 || to < from) return null;
  try {
    final json = jsonDecode(answer.substring(from, to + 1));
    if (json is! Map || json['passed'] is! bool) return null;
    final missing = json['missing'];
    return (
      passed: json['passed'] as bool,
      feedback: '${json['feedback'] ?? ''}',
      missing: [
        if (missing is List)
          for (final m in missing.take(3)) '$m',
      ],
    );
  } on FormatException {
    return null;
  }
}
