/// What the PC would write: `state.json`, `library.json` and a session's
/// detail, from the visitor's records.
library;

import 'package:book_guard_app/site/grading.dart';
import 'package:book_guard_app/src/pace/month_pace.dart';
import 'package:book_guard_app/src/pace/rules.dart';

/// Pages in a day that open the lock even while behind.
const dailyPassPages = 20;

/// One JSON object.
typedef Json = Map<String, dynamic>;

List<Json> _list(Json db, String key) => (db[key] as List).cast<Json>();

/// The book being read, or null.
Json? currentBook(Json db) => _bookOf(db, db['current']);

Json? _bookOf(Json db, Object? isbn) {
  for (final b in _list(db, 'books')) {
    if (b['isbn'] == isbn) return b;
  }
  return null;
}

int _pages(Json s) => (s['end_page'] as int) - (s['start_page'] as int) + 1;

int _minutes(Json s) =>
    DateTime.parse('${s['ended_at']}')
        .difference(DateTime.parse('${s['started_at']}'))
        .inMinutes;

DateTime _day(Json s) {
  final at = DateTime.parse('${s['ended_at']}').toLocal();
  return utcDay(at.year, at.month, at.day);
}

/// Credited pages per day.
Map<DateTime, int> creditsOf(Json db) {
  final out = <DateTime, int>{};
  for (final s in _list(db, 'sessions')) {
    if (s['status'] != 'credited') continue;
    out[_day(s)] = (out[_day(s)] ?? 0) + _pages(s);
  }
  return out;
}

/// The plan's constants (`_pace_inputs.rules`), from the visitor's first month.
Map<String, Object> rulesJson(String paceStart) => {
  'pace_start': paceStart,
  'monthly_goal_start': paceStart,
  'monthly_pages': 1000,
  'quota_switch': paceStart,
  'resplit': paceStart,
  'bank': paceStart,
  'workday_pages': 20,
  'offday_pages': 40,
  'workdays': [1, 2, 3],
  'midweek_days': [1, 2, 3],
  'weekend_days': [5, 6],
  'midweek_weight': 15,
  'edge_weight': 30,
  'weekend_weight': 50,
  'weekend_cap': 60,
};

/// `Reading/state.json`.
Json stateJson(Json db, DateTime now) {
  final today = utcDay(now.year, now.month, now.day);
  final credits = creditsOf(db);
  final rules = rulesJson('${db['pace_start']}');
  final pace = computePace(
    PlanRules.fromJson(rules)!,
    credits,
    today,
    (_) => false,
  );
  final read = credits[today] ?? 0;
  final locked = pace.behind > 0 && read < dailyPassPages;
  final book = currentBook(db);
  final open = db['open_start'] as Json?;
  final sessions = _list(db, 'sessions');
  final ends = [
    for (final s in sessions)
      if (s['isbn'] == db['current']) s['end_page'] as int,
  ];
  return {
    'generated_at': now.toIso8601String(),
    'locked': locked,
    'reason': locked
        ? '${pace.behind} pages behind: the PC would be locked'
        : 'on pace: the PC would be open',
    'book': book == null
        ? null
        : {...book, 'latest_page': ends.isEmpty ? null : ends.last},
    'pace': {
      'month': isoDay(today).substring(0, 7),
      'target': pace.target,
      'pages': pace.pages,
      'required': pace.line,
      'behind': pace.behind,
      'carried_debt': pace.carriedDebt,
      'today_required': pace.required,
      'today_quota': pace.required,
      'pages_today': read,
      'bonus_today': pace.required > 0 && read >= pace.required,
    },
    'open_start': open,
    'todo': [
      if (book == null) 'Add a book.',
      for (final s in sessions)
        if (s['status'] == 'needs-quiz')
          'Write a summary of p. ${s['start_page']}-${s['end_page']}.',
    ],
    'sessions': [
      for (final s in sessions.reversed.take(30).toList().reversed)
        _session(db, s),
    ],
    'photos': _list(db, 'photos').reversed.take(40).toList(),
    'pace_inputs': {
      'today': isoDay(today),
      'rules': rules,
      'credits': {for (final e in credits.entries) isoDay(e.key): e.value},
      'free_days': <String>[],
    },
  };
}

Json _session(Json db, Json s) {
  final attempts = _list(s, 'attempts');
  final failed = s['status'] == 'needs-quiz' && attempts.isNotEmpty;
  return {
    'id': s['id'],
    'start_page': s['start_page'],
    'end_page': s['end_page'],
    'pages': _pages(s),
    'minutes': _minutes(s),
    'status': s['status'],
    'started_at': s['started_at'],
    'ended_at': s['ended_at'],
    'photo_start': s['started_at'],
    'photo_end': s['ended_at'],
    'book': _bookOf(db, s['isbn'])?['title'] ?? '',
    'detail': 'sessions/${s['id']}',
    'retry': failed ? attempts.last : null,
  };
}

/// One session's detail file.
Json? sessionDoc(Json db, String id) {
  for (final s in _list(db, 'sessions')) {
    if (s['id'] != id) continue;
    final attempts = _list(s, 'attempts');
    return {
      'book': _bookOf(db, s['isbn'])?['title'] ?? '',
      'photos': s['photos'],
      'summary': attempts.isEmpty ? '' : attempts.last['summary'],
      'feedback': attempts.isEmpty ? '' : attempts.last['feedback'],
    };
  }
  return null;
}

/// `Reading/library.json`.
Json libraryJson(Json db) => {
  'books': [
    for (final book in _list(db, 'books').reversed) _libraryBook(db, book),
  ],
};

Json _libraryBook(Json db, Json book) {
  final mine = [
    for (final s in _list(db, 'sessions'))
      if (s['isbn'] == book['isbn']) s,
  ];
  final current = book['isbn'] == db['current'];
  return {
    ...book,
    'current': current,
    'status': current ? 'reading' : 'finished',
    'first_read_at': mine.isEmpty ? null : mine.first['started_at'],
    'last_read_at': mine.isEmpty ? null : mine.last['ended_at'],
    'finished_at': current || mine.isEmpty ? null : mine.last['ended_at'],
    'pages_read': mine.fold(
      0,
      (a, s) => a + (s['status'] == 'credited' ? _pages(s) : 0),
    ),
    'last_page_read': mine.isEmpty ? null : mine.last['end_page'],
    'sessions': [
      for (final s in mine.reversed)
        {..._session(db, s), 'attempts': s['attempts'], 'photos': s['photos']},
    ],
    'notes': [
      for (final n in _list(db, 'notes'))
        if (n['isbn'] == book['isbn']) n,
    ],
  };
}

/// Summaries waiting for the visitor's chatbot.
List<({String id, String label, String prompt})> awaitingGrades(Json db) {
  final waiting = db['awaiting'] as Map;
  return [
    for (final s in _list(db, 'sessions'))
      if (waiting[s['id']] case final Map<dynamic, dynamic> w)
        (
          id: '${s['id']}',
          label: 'p. ${s['start_page']}-${s['end_page']}',
          prompt: gradingPrompt(
            book:
                '${_bookOf(db, s['isbn'])?['title']} by '
                '${_bookOf(db, s['isbn'])?['author']}',
            startPage: s['start_page'] as int,
            endPage: s['end_page'] as int,
            summary: '${w['summary']}',
            checklist: [
              if (_list(s, 'attempts') case [..., final last])
                for (final m in last['missing'] as List? ?? const []) '$m',
            ],
          ),
        ),
  ];
}
