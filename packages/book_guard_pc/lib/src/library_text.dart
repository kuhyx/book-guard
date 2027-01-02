/// The library as lines for the terminal, or as Markdown.
library;

import 'package:book_guard_pc/src/library.dart';
import 'package:book_guard_pc/src/notes.dart';
import 'package:python_compat/python_compat.dart';

String _day(String? iso) => switch (iso ?? '') {
  '' => '-',
  final text when text.length > 10 => text.substring(0, 10),
  final text => text,
};

String _or(String text, String other) => text.isEmpty ? other : text;

String _by(LibraryBook one) =>
    one.book.author.isEmpty ? '' : ' -- ${one.book.author}';

String _pages(LibraryBook one) {
  final last = one.book.pages ?? 0;
  return 'p. ${one.lastPageRead}/${last == 0 ? '?' : last}, '
      '${one.pagesRead} pages credited';
}

/// The book in one line; the one being read has a star.
String libraryLine(LibraryBook one) {
  final finished = one.finishedAt ?? '';
  final when = finished.isEmpty
      ? 'read ${_day(one.firstReadAt)} .. ${_day(one.lastReadAt)}'
      : 'finished ${_day(finished)}';
  return '${one.current ? '*' : ' '} ${one.book.isbn}  ${one.book.title}'
      '${_by(one)}  [${one.status.label}] ${_pages(one)}; $when; '
      '${one.sessions.length} sessions, ${one.notes.length} notes';
}

/// Every book in a line.
List<String> libraryLines(List<LibraryBook> books) => books.isEmpty
    ? const ['No books registered yet.']
    : [...books.map(libraryLine)];

List<String> _attemptLines(Attempt one) {
  final who = _or(one.grader, one.graded ? '?' : 'ungraded');
  final at = one.id.indexOf('#');
  final number = at < 0 ? '1' : _or(one.id.substring(at + 1), '1');
  return [
    '    $number. ${one.passed ? 'passed' : 'failed'} ($who)',
    '      summary: ${_or(one.summary, '-')}',
    '      grader: ${_or(one.feedback, '-')}',
  ];
}

String _count(int? number) => '${number ?? 'None'}';

String _sessionHead(LibrarySession one) =>
    '${_day(one.endedAt)}  ${one.estimated ? '≈ ' : ''}'
    'p. ${_count(one.startPage)}-${_count(one.endPage)} '
    '(${_count(one.pages)} p, ${_count(one.minutes)} min) ${one.status}';

String _noteHead(Note note) {
  final where = [
    if ((note.page ?? 0) != 0) 'p. ${note.page}',
    if (note.chapter.isNotEmpty) note.chapter,
  ].join(', ');
  return '${_day(note.updatedAt)}${where.isEmpty ? '' : ' ($where)'}';
}

List<String> _orDash(Iterable<String> lines) =>
    lines.isEmpty ? const ['  -'] : [...lines];

/// One book with its chapters, its sessions and every attempt, and its notes.
List<String> bookDetail(LibraryBook one) => [
  pythonStrip(libraryLine(one)),
  '',
  'Chapters:',
  ..._orDash([
    for (final (:start, :title) in one.book.chapters) '  p. $start: $title',
  ]),
  '',
  'Sessions:',
  ..._orDash([
    for (final session in one.sessions) ...[
      '  ${_sessionHead(session)}',
      ...session.attempts.expand(_attemptLines),
    ],
  ]),
  '',
  'Notes:',
  ..._orDash([
    for (final note in one.notes) '  ${_noteHead(note)}: ${note.text}',
  ]),
];

List<String> _section(String title, Iterable<String> lines) =>
    lines.isEmpty ? const [] : ['### $title', '', ...lines, ''];

String _dates(LibraryBook one) =>
    '- first read ${_day(one.firstReadAt)}, '
    'last read ${_day(one.lastReadAt)}, finished ${_day(one.finishedAt)}';

List<String> _markdownBook(LibraryBook one) => [
  '## ${one.book.title}${_by(one)}',
  '',
  '- ISBN ${one.book.isbn}, ${one.status.label}, ${_pages(one)}',
  _dates(one),
  '',
  ..._section('Chapters', [
    for (final (:start, :title) in one.book.chapters) '- p. $start: $title',
  ]),
  ..._section('Notes', [
    for (final note in one.notes) '- **${_noteHead(note)}**: ${note.text}',
  ]),
  if (one.sessions.isNotEmpty) ...['### Sessions', ''],
  for (final session in one.sessions) ...[
    '#### ${_sessionHead(session)}',
    '',
    if (session.attempts.lastOrNull case final last?) ...[
      _or(last.summary, '_no summary_'),
      '',
      '> Grader (${_or(last.grader, '-')}): ${last.feedback}',
      '',
    ],
  ],
];

/// The books as one Markdown text.
String libraryMarkdown(List<LibraryBook> books) {
  final text = [
    '# Reading library',
    '',
    ...books.expand(_markdownBook),
  ].join('\n');
  return '${pythonStrip(text)}\n';
}
