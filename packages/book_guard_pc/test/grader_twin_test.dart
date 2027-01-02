import 'dart:convert';

import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/local_model.dart';
import 'package:book_guard_pc/src/model_answer.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/prompt.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/votes.dart';
import 'package:test/test.dart';

import 'twin.dart';

PhotoRecord _photo(int page, String text, {String name = 'a.jpg'}) =>
    PhotoRecord(
      sha: 'sha$page',
      name: name,
      takenAt: '2026-12-01T10:00:00+01:00',
      uploadedAt: '2026-12-01T10:00:00+01:00',
      kind: PhotoWord.page,
      page: page,
      text: text,
    );

const _read = EbookSpan(key: 'k', isbn: '1', startOffset: 0, endOffset: 9);

void main() {
  test('the grader asks and hears what the Python one does', () async {
    final book = Book(
      isbn: '9788382220773',
      title: 'Zbrodnia i kara',
      author: 'Fiodor Dostojewski',
      pages: 611,
      registeredAt: Moment.parse('2026-10-13T19:21:40+00:00'),
    );
    final sessions = [
      for (final ebook in [null, _read])
        for (final middle in [null, _photo(15, 'środek')])
          for (final name in ['a.jpg', PhotoWord.manualStart])
            Session(
              _photo(10, 'Pierwsza „strona”', name: name),
              _photo(20, ''),
              null,
              ebook: ebook,
            )..check = middle,
    ];
    final cases = [
      for (final session in sessions)
        for (final known in [book, null])
          for (final span in ['', 'The text\nof the book'])
            for (final list in const [
              <String>[],
              ['the flight', 'the letter'],
            ])
              (session: session, book: known, span: span, list: list),
    ];
    const summary = '  Bohater wraca do domu.\n';
    const answers = [
      '{"passed": true, "feedback": "ok"}',
      '```json\n{"a": "two\nlines\tand a tab"}\n```',
      '{"kind": "toc"},\n---TEXT---\n```\nWstęp 7\n```',
      'no json "at" all',
      "it's [1, 2]",
      '[1, 2]',
      '',
      r'{"a": "a \"quote\" and \\"}',
    ];
    final outputs = [
      '',
      'some words\n',
      'ż' * 400,
      jsonEncode({
        'type': 'result',
        'is_error': true,
        'result': ' limit reached ',
        'api_error_status': 429,
      }),
      '{"type":"result","result":"${'x' * 400}"}\n{"type":"result"',
    ];
    final votes = [
      for (final flags in <Map<String, Object?>>[
        {},
        {'off_topic': true, 'contradicts': ''},
        {'other_book': false, 'contradicts': 'He DIED, in May!'},
        {'other_book': false, 'contradicts': 'short'},
        {'off_topic': 'yes', 'contradicts': null},
        {'off_topic': false},
      ])
        for (final passed in [true, false])
          {
            'passed': passed,
            'feedback': 'why',
            'missing': ['a', ' ', 2, 'c ', 'd'],
            ...flags,
          },
    ];
    const source = 'and he died in may, alone';
    const windows = [(10, 0), (30000, 0), (30721, 0), (100, 2)];
    const tallies = [
      [true, false, false],
      [true, true, false],
      [false, false, false],
    ];
    Map<String, Object?>? row(PhotoRecord? photo) => photo == null
        ? null
        : {'page': photo.page, 'text': photo.text, 'name': photo.name};
    final theirs =
        (await askPython('grader_twin.py', {
              'prompts': [
                for (final one in cases)
                  {
                    'start': row(one.session.start),
                    'check': row(one.session.check),
                    'end': row(one.session.end),
                    'pages': one.session.pages,
                    'ebook': one.session.estimated,
                    'book': one.book == null
                        ? null
                        : {'label': one.book!.label, 'isbn': one.book!.isbn},
                    'span': one.span,
                    'checklist': one.list,
                    'summary': summary,
                  },
              ],
              'answers': answers,
              'outputs': outputs,
              'votes': [
                for (final answer in votes)
                  {'answer': answer, 'source': source},
              ],
              'windows': [
                for (final (length, images) in windows) [length, images],
              ],
              'tally': tallies,
            }))!
            as Map<String, Object?>;
    Object? parsed(String text) {
      try {
        return parseAnswer(text, 'claude');
      } on ModelUnavailable catch (error) {
        return error.message;
      }
    }

    expect(graderSystem, theirs['system']);
    expect([
      for (final one in cases)
        gradePrompt(
          one.book,
          one.session,
          summary,
          GradeContext(span: one.span, checklist: one.list),
        ),
    ], theirs['prompts']);
    expect([
      for (final hasText in [true, false]) localReminder(hasText: hasText),
    ], theirs['reminders']);
    expect([for (final text in answers) parsed(text)], theirs['answers']);
    expect([for (final text in outputs) whyFailed(text)], theirs['why']);
    expect([
      for (final answer in votes)
        if (voteOf(answer, source) case final vote)
          [vote.passed, vote.feedback, vote.missing],
    ], theirs['votes']);
    expect([
      for (final (length, images) in windows)
        windowFor('x' * length, images: images),
    ], theirs['windows']);
    expect([
      for (final votes in tallies)
        [
          for (final all in [true, false]) tally(votes, unanimousFail: all),
        ],
    ], theirs['tally']);
  });
}
