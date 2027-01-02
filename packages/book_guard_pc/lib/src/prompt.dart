/// What the grader is asked: the evidence, the book's text, the summary.
///
/// It never sees all pages that were read, so what it cannot check is no
/// reason to fail. A failed summary is told what is missing, and a rewrite is
/// judged only on that.
library;

import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:python_compat/python_compat.dart';

/// What the grader is.
const graderSystem =
    'You check whether a person really read a stretch of a printed book, '
    'from their own short summary. You are fair but not gullible. You '
    'answer with one JSON object and nothing else.';

/// The most topics that a fail names.
const maxMissing = 3;

const _missing =
    'On a FAIL, always list in "missing" 1-$maxMissing main events of THESE'
    ' pages that a summary of them would be about, so the reader sees which'
    ' part you expected. Name each as a topic (e.g. "what he did after'
    ' arriving in the village"), never the answer itself.';

const _answer =
    'Answer ONLY with JSON: {"passed": true|false, "feedback": "<one or two'
    ' sentences addressed to the reader>", "missing": ["<topic>", ...]}';

const _rewriteMissing =
    'On a FAIL, list in "missing" the points it still does not touch.';

const _unverifiable =
    ' Anything in the summary you cannot check against the text above is NEVER'
    ' a reason to fail -- it is expected, it comes from pages you were not'
    ' given, and it counts FOR the reader. Your own memory of the book is not'
    " evidence against them either. Never call a claim 'unsupported',"
    " 'unverified' or 'not in the pages' as a reason to fail.";

/// What the grader gets besides the photos and the summary.
class GradeContext {
  /// Creates it.
  const new({this.span = '', this.checklist = const []});

  /// The book's own text for the stretch, if there is a file of it.
  final String span;

  /// For a rewrite: what was missing before.
  final List<String> checklist;
}

/// The whole prompt for [summary] of [session].
String gradePrompt(
  Book? book,
  Session session,
  String summary, [
  GradeContext context = const GradeContext(),
]) {
  final title = book?.label ?? 'an unregistered book';
  final head = 'Book: $title (ISBN ${book?.isbn ?? 'unknown'}).';
  final told = [
    "--- the reader's summary of what they read ---",
    pythonStrip(summary),
    '---',
  ];
  final hasText = context.span.isNotEmpty;
  final rewrite = context.checklist.isNotEmpty;
  if (session.estimated) {
    return [
      head,
      _flow('''
        The reader read this stretch in an e-book reader app, about
        pages ${session.start.page}-${(session.end.page ?? 0) - 1} of their
        paper copy (${session.pages} pages; the e-book is another edition,
        so page numbers are estimates). Below is exactly the text they
        had on screen, from where they started to where they stopped.'''),
      '--- the text they read ---',
      if (hasText) context.span else '(the text is not available)',
      ...told,
      _flow('''
        The text above is the whole stretch, but a summary of dozens of
        pages leaves out most of it, and the reader may have read a
        little past either end.$_unverifiable'''),
      ...rewrite ? _rewriteRules(context.checklist) : _ebookRules,
      _answer,
    ].join('\n');
  }
  final between = session.check == null ? '' : ', a check page in between,';
  return [
    head,
    _flow('''
      The reader read pages ${session.start.page}-${session.end.page}
      (${session.pages} pages). They photographed the page they started
      on$between
      and the page where they STOPPED -- the stop page was read too.'''),
    'Transcribed text of those photos (OCR: expect garbled words):',
    for (final (role, photo) in [
      ('where they started', session.start),
      ('a check page in the middle', session.check),
      ('where they STOPPED -- the last page read', session.end),
    ])
      if (photo != null && photo.name != PhotoWord.manualStart) ...[
        '--- page ${photo.page} ($role) ---',
        if (photo.text.isEmpty) '(no legible text)' else photo.text,
      ],
    if (hasText) ...[
      _flow('''
        --- the book's own text for this stretch (from a digital edition,
        located by matching the photos; it may be another language or
        edition, so wording and page breaks can differ) ---'''),
      context.span,
    ],
    ...told,
    _seen(session, hasText: hasText),
    ...rewrite ? _rewriteRules(context.checklist) : _rules(hasText: hasText),
    _answer,
  ].join('\n');
}

// A text over more lines as one line.
String _flow(String text) => text.trimLeft().replaceAll(_breaks, ' ');

final _breaks = RegExp(r'\n\s*');

String _seen(Session session, {required bool hasText}) {
  final shown = hasText
      ? "The book's text above covers the stretch, but it was located by"
            ' matching and may be another edition or language: its edges can be'
            ' off by pages, so a detail you do not find in it proves nothing.'
      : 'You were shown ONLY ${session.evidence.length} photographed pages, not'
            ' the ${session.pages} pages the reader read: most of what a real'
            ' reader remembers is on pages you have not seen.';
  return '$shown$_unverifiable';
}

// All real fails were false alarms ("too broad", "add the details"), so a
// summary fails only for another part or book, or for contradicting the text.
List<String> _rules({required bool hasText}) => [
  _flow('''
    Judge only whether the summary is about these pages of this book.
    Pace and time are checked elsewhere: never judge them. A summary
    of dozens of pages leaves out most details: never fail it for
    omitting anything, for staying with broad themes, or because its
    claims are also on the photographed pages. Remarks about their own
    reading (e.g. that they did not read the stop page) are not
    content: ignore them.'''),
  _flow('''
    PASS unless one of two things holds. (1) It is
    off-topic${hasText ? _offTopicText : _offTopicPhotos}
    (2) It clearly contradicts
    ${hasText ? "the book's text above" : 'the photographed pages'}
    (a direct conflict -- not a detail you cannot
    find).${hasText ? _betweenPhotos : ''} Minor inaccuracies,
    imperfect recall, typos, an informal tone and any language (e.g.
    Polish) are fine.'''),
  _missing,
];

const _offTopicText =
    ' -- being about the right book is not enough, a summary of its'
    ' other chapters is off-topic too: nothing in it matches the'
    " book's text above (another part of the book, or another"
    ' book).';

const _offTopicPhotos =
    ': it is plainly about another book or subject. You see'
    ' only the first and last page: content that is not on them'
    ' is the pages between, never a sign of another part.';

const _betweenPhotos =
    " Use the book's text to see what lies between the photographed pages.";

final List<String> _ebookRules = [
  _flow('''
    Judge only whether the summary is about this text. Pace and time
    are checked elsewhere: never judge them. Never fail it for
    omitting anything, for staying with broad themes, or because it
    draws on the beginning of the text. Remarks about their own
    reading are not content: ignore them.'''),
  _flow('''
    PASS unless it is about another part of the book or another book
    (nothing in it matches the text above: knowing the famous plot
    is no proof of reading THIS stretch), or it clearly contradicts
    the text above (a direct conflict -- not a detail you cannot
    find). Minor inaccuracies, imperfect recall, typos, an informal
    tone and any language (e.g. Polish) are fine.'''),
  _missing,
];

List<String> _rewriteRules(List<String> checklist) => [
  _flow('''
    This is a REWRITE. The previous summary failed, and the grader
    promised to accept it once it also covered:'''),
  for (final item in checklist) '- $item',
  _flow('''
    PASS unless the rewrite is still off-topic (about another book or
    another part of this one: it touches none of these points) or it
    clearly contradicts the text. A sentence on a point, a mention of
    it, partial or misremembered details: all fine, in the reader's
    own words and any language (kuhy, 2026-11-24: a fail for missing
    details is never a real reason). Never judge pace, time or the
    stop page, and never fail for anything you cannot verify.'''),
  _rewriteMissing,
];

/// What only the local grader is told besides, as it read the rule backwards
/// and failed real summaries for going past the photos. With the book's text
/// it can tell another part of the book, so then it is asked for that.
String localReminder({required bool hasText}) => hasText
    ? '\n\nREMINDER before you answer: PASS unless the summary is about another'
          ' book or another part of this one, or directly contradicts the text.'
          ' A short, vague or broad summary that leaves out most events still'
          ' PASSES when it is about these pages; missing details and claims'
          ' that are also on the photographed pages are never a reason to fail.'
          ' Add two fields to the JSON: "off_topic": true|false (another book'
          ' or another part of this one) and "contradicts": "" -- or, only for'
          ' a direct conflict, the words of the text above that the summary'
          ' conflicts with, copied exactly.'
    : '\n\nREMINDER before you answer: you see only the first and last page, so'
          ' most of a real summary is on pages you have not seen -- expected,'
          ' never a reason to fail. PASS unless the summary is plainly about'
          ' another book or subject, or directly contradicts the photographed'
          ' pages. A short, vague or broad summary still PASSES.'
          ' Add two fields to the JSON: "other_book": true|false (true only'
          ' when it is about a different book or subject: other people, places'
          " and events than this book's -- the same people at another time is"
          ' this book) and "contradicts": "" -- or, only for a direct conflict,'
          ' the words of the photographed page that the summary conflicts with,'
          ' copied exactly; something you cannot find there is no conflict.';
