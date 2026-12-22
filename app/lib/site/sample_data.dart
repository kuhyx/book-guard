/// Invented books and reading history, dated from today.
library;

import 'package:book_guard_app/src/pace/rules.dart';

/// The visitor's database on first open.
Map<String, dynamic> sampleDb(DateTime now) {
  final today = utcDay(now.year, now.month, now.day);
  final start = DateTime.utc(now.year, now.month - 1);
  final books = [
    _book('sample-1', 'The Lighthouse Ledger', 'Ada Vell', 640),
    _book('sample-2', 'Salt and Cartography', 'Tomas Ferrin', 720),
    _book('sample-3', 'A Field Guide to Quiet Rivers', 'June Harrow', 900),
  ];
  final sessions = <Map<String, dynamic>>[];
  var book = 0;
  var page = 1;
  var n = 0;
  for (var d = start; d.isBefore(today); d = addDays(d, 1)) {
    final pages = const [34, 28, 40, 31, 0, 45, 38][n++ % 7];
    if (pages == 0) continue;
    if (page + pages - 1 > (books[book]['pages']! as int) && book < 2) {
      book++;
      page = 1;
    }
    final at = DateTime(d.year, d.month, d.day, 19);
    sessions.add(
      _session(books[book], page, pages, at, 'credited', [
        {
          'passed': true,
          'summary': 'A sample summary of this stretch.',
          'feedback': 'Sample entry.',
          'grader': 'sample',
        },
      ]),
    );
    page += pages;
  }
  // One finished read still waiting for its summary, ready to try.
  final waiting = now.subtract(const Duration(minutes: 40));
  sessions.add(_session(books[book], page, 12, waiting, 'needs-quiz', []));
  return {
    'books': books,
    'current': books[book]['isbn'],
    'pace_start': isoDay(start),
    'sessions': sessions,
    'photos': <dynamic>[],
    'notes': <dynamic>[],
    'open_start': null,
    'awaiting': <String, dynamic>{},
    'responses': <String, dynamic>{},
  };
}

Map<String, dynamic> _book(String isbn, String title, String author, int n) => {
  'isbn': isbn,
  'title': title,
  'author': author,
  'pages': n,
};

Map<String, dynamic> _session(
  Map<String, dynamic> book,
  int page,
  int pages,
  DateTime ended,
  String status,
  List<Map<String, dynamic>> attempts,
) => {
  'id': 'session:sample-${ended.millisecondsSinceEpoch}',
  'isbn': book['isbn'],
  'start_page': page,
  'end_page': page + pages - 1,
  'started_at': ended.subtract(Duration(seconds: pages * 70)).toIso8601String(),
  'ended_at': ended.toIso8601String(),
  'status': status,
  'attempts': attempts,
  'photos': <dynamic>[],
};
