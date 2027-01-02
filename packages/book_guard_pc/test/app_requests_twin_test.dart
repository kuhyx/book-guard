/// The requests of the app about books and times, and the corrections on the
/// command line: Dart and Python answer the same and leave the same files.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/app_requests.dart';
import 'package:book_guard_pc/src/book_sources.dart';
import 'package:book_guard_pc/src/claude.dart';
import 'package:book_guard_pc/src/corrections.dart';
import 'package:book_guard_pc/src/grader.dart';
import 'package:book_guard_pc/src/local_model.dart';
import 'package:book_guard_pc/src/lookup.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:test/test.dart';

import 'steps.dart';

const _polish = '9788382220773';
const _english = '9780306406157';
const _bn = 'https://data.bn.org.pl/api/institutions/bibs.json?isbnIssn=';
const _google = 'https://www.googleapis.com/books/v1/volumes?q=isbn%3A';
const _publishers = 'https://e-isbn.pl/IsbnWeb/api.xml?isbn=';

final Map<String, String> _pages = {
  '$_bn$_polish&limit=5': jsonEncode({
    'bibs': [
      {'isbnIssn': 'other', 'marc': <String, Object?>{}},
      {
        'isbnIssn': '8382220771 $_polish',
        'marc': {
          'fields': [
            {'001': 'x'},
            {
              '100': {
                'subfields': [
                  {'a': 'Dostojewski, Fiodor,'},
                  {'d': '(1821-1881).'},
                ],
              },
            },
            {
              '245': {
                'subfields': [
                  {'a': 'Zbrodnia i kara :'},
                  {'b': 'powieść /'},
                ],
              },
            },
            {
              '300': {
                'subfields': [
                  {'a': '611, [5] stron ;'},
                ],
              },
            },
          ],
        },
      },
    ],
  }),
  'https://openlibrary.org/isbn/$_english.json': jsonEncode({
    'title': 'Gödel',
    'authors': [
      {'key': '/authors/OL1A'},
    ],
  }),
  'https://openlibrary.org/authors/OL1A.json': jsonEncode({'name': 'D. H.'}),
  '$_publishers$_english':
      '<Product><TitleText> T </TitleText><Subtitle>S</Subtitle> '
      '<PersonName>P</PersonName> <ExtentValue>777</ExtentValue> '
      '<ExtentUnit>03</ExtentUnit></Product>',
};

void main() {
  test('the requests and the corrections do the same', () async {
    final both = Steps()..now = DateTime.utc(2026, 12, 11, 8, 0, 0, 0, 250);
    final Steps(:home, :pools) = both;
    var pages = <String, String>{};
    final asked = <String>[];
    final app = AppRequests(
      Grader(
        home,
        pools,
        claude: Claude(home, program: '/bin/false'),
        local: LocalModel((_) {}),
        findSpan: (_, _) async =>
            (text: '', scores: const <double>[], reason: ''),
      ),
      lookup: Lookup(
        home,
        pause: (_) async {},
        fetch: (url) async {
          asked.add('$url');
          final body = pages['$url'];
          if (body == 'down') throw SourceUnavailable('$url');
          return body == null ? null : utf8.encode(body);
        },
      ),
      read: (_) async => throw StateError('no photo here'),
      kick: (_) async {},
    );
    Future<void> ask(
      String type,
      Map<String, Object?> fields, {
      Map<String, String> from = const {},
      Duration later = const Duration(minutes: 1),
    }) async {
      both.now = both.now.add(later);
      pages = from;
      asked.clear();
      final request = {...fields, 'type': type};
      await both.step('request', {'request': request, 'pages': from}, () async {
        final reply = await app.handlers[type]!(request);
        return [reply.toRow('x'), ...asked];
      });
    }

    Future<void> byHand(
      String? at, {
      int? page,
      String? end,
      String session = '',
      String reason = ' lost photo ',
    }) => both.step(
      'by_hand',
      {
        'session': session,
        'at': at,
        'end': end,
        'page': page,
        'reason': reason,
      },
      () async {
        final (from, to) = (
          Moment.parse(at!),
          end == null ? null : Moment.parse(end),
        );
        try {
          return page == null
              ? await home.widen(session, from, to, reason, pools)
              : await home.startByHand(
                  page: page,
                  at: from,
                  reason: reason,
                  pools: pools,
                );
        } on Refused catch (error) {
          return error.message;
        }
      },
    );

    final down = {
      for (final isbn in [_polish, _english]) ...{
        'https://openlibrary.org/isbn/$isbn.json': 'down',
        '$_publishers$isbn': 'down',
        '$_google$isbn': 'down',
        '$_bn$isbn&limit=5': 'down',
      },
      '${_bn}0306406152&limit=5': 'down',
      '${_bn}8382220778&limit=5': 'down',
    };
    await ask('edit_book', {'title': 'no book yet'});
    await byHand('2026-12-11T08:30:00+01:00', page: 3);
    for (final isbn in [null, '12', _polish]) {
      await ask('register', {'isbn': isbn}, from: down);
    }
    // They still want quiet, and later they do not.
    await ask('lookup', {'isbn': _polish}, from: _pages);
    await ask(
      'register',
      {'isbn': '978-83-8222-077-3'},
      from: _pages,
      later: const Duration(hours: 2),
    );
    await ask('register', {'isbn': _english, 'pages': ' 12 '}, from: _pages);
    await ask('lookup', {'isbn': _english});
    await ask('register', {
      'isbn': '9781111111113',
      'title': ' My own ',
      'author': 'Me',
      'pages': true,
    });
    await ask('lookup', {'isbn': '9781111111113'});
    for (final fields in <Map<String, Object?>>[
      {'pages': ''},
      {'pages': 'x'},
      {'isbn': '1'},
      {'title': ' ', 'author': '', 'pages': 300},
      {
        'chapters': [
          {'start': 9, 'title': 'Ż'},
          {'start': 1, 'title': 'A'},
          'bad',
        ],
      },
      {'isbn': '9782222222224', 'title': 'New'},
    ]) {
      await ask('edit_book', fields);
    }
    for (final (isbn, at) in [
      (_polish, null),
      (_english, '2026-12-11T09:00:00'),
      (_english, '2026-12-11T11:20:00+01:00'),
      ('9783333333335', null),
      ('bad', null),
    ]) {
      await ask('switch_book', {'isbn': isbn, 'at': at});
    }
    for (final root in [both.ours, both.theirs]) {
      File('$root/Reading/books/failed/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
    for (final name in ['', '../a', '.a', 'b.pdf', 'a.pdf', 'a.pdf']) {
      await ask('retry_book', {'file': name});
    }
    both.now = DateTime.utc(2026, 12, 11, 12);
    await byHand('2026-12-11T14:00:00+01:00', page: 3);
    await byHand('2026-12-10T12:00:00+01:00', page: 3);
    await byHand('2026-12-11T12:10:00+01:00', page: 3, reason: ' ');
    await byHand('2026-12-11T12:10:00+01:00', page: 3);
    await byHand('2026-12-11T12:20:00+01:00', page: 5);
    await byHand('2026-12-11T12:20:00+01:00', session: 'session:none');
    await ask('session_times', {'session_id': 'session:none'});
    await ask('summary', {'session_id': 'session:none'});

    await both.compare([
      'data/ledger.json',
      'data/isbn_cache.json',
      'data/lookup_sources.json',
      'data/index_job.json',
    ]);
  });
}
