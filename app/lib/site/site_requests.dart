/// What the PC does with a read page number and with a request file.
library;

import 'package:book_guard_app/site/grading.dart';
import 'package:book_guard_app/site/site_state.dart';
import 'package:book_guard_app/src/local_session.dart';

/// Reading time a page needs (`_constants.MIN_SECONDS_PER_PAGE`).
const secondsPerPage = 35;

/// The longest a session can be (`_constants.MAX_SESSION`).
const maxSession = Duration(hours: 6);

/// Takes the page number of an uploaded photo (`_sessions.py`, simplified).
void applyPhoto(
  Map<String, dynamic> db,
  String name,
  int page,
  String sha,
  DateTime now,
) {
  final photos = db['photos'] as List;
  if (photos.any((p) => (p as Map)['name'] == name)) return;
  final label = name.split('_').first;
  final book = currentBook(db);
  var reason = '';
  final last = book?['pages'] as int?;
  final open = db['open_start'] as Map<String, dynamic>?;
  if (book == null) {
    reason = 'no book';
  } else if (page < 1 || (last != null && page > last)) {
    reason = 'no such page';
  } else if (label == 'start') {
    db['open_start'] = {
      'page': page,
      'sha': sha,
      'taken_at': now.toIso8601String(),
      'name': name,
      'isbn': book['isbn'],
    };
  } else if (label == 'stop') {
    final from = open?['page'] as int?;
    final at = DateTime.tryParse('${open?['taken_at']}');
    if (open == null || from == null || at == null || page < from) {
      reason = 'no start';
    } else if (page == from && now.difference(at).inSeconds < retakeSeconds) {
      open['taken_at'] = now.toIso8601String();
    } else {
      final seconds = now.difference(at).inSeconds;
      final ok =
          seconds >= (page - from + 1) * secondsPerPage &&
          seconds <= maxSession.inSeconds;
      (db['sessions'] as List).add({
        'id': sessionId('${open['sha']}', sha),
        'isbn': open['isbn'],
        'start_page': from,
        'end_page': page,
        'started_at': open['taken_at'],
        'ended_at': now.toIso8601String(),
        'status': ok ? 'needs-quiz' : 'too-fast',
        'attempts': <dynamic>[],
        'photos': [
          _shot('start', '${open['name']}', from),
          _shot('stop', name, page),
        ],
      });
      db['open_start'] = null;
    }
  }
  photos.add({
    'name': name,
    'file': 'inbox/$name',
    'thumb': 'inbox/$name',
    'kind': 'page',
    'page': page,
    'status': reason.isEmpty ? 'ok' : 'rejected',
    'reason': reason,
    'taken_at': now.toIso8601String(),
  });
}

Map<String, dynamic> _shot(String role, String name, int page) => {
  'role': role,
  'page': page,
  'file': 'inbox/$name',
  'thumb': 'inbox/$name',
};

/// Answers one request file into `db['responses']`.
void handleRequest(Map<String, dynamic> db, Map<String, dynamic> r) {
  final id = '${r['id']}';
  void answer({required bool ok, String? code}) =>
      (db['responses'] as Map)[id] = {'ok': ok, 'code': code};
  Map<String, dynamic>? find(String list, String key, Object? value) {
    for (final e in db[list] as List) {
      if ((e as Map)[key] == value) return e as Map<String, dynamic>;
    }
    return null;
  }

  switch (r['type']) {
    case 'summary':
      final session = find('sessions', 'id', r['session_id']);
      final text = '${r['summary'] ?? ''}'.trim();
      if (session == null || session['status'] != 'needs-quiz') {
        answer(ok: false, code: 'not_waiting');
      } else if (text.length < minSummaryChars) {
        (db['responses'] as Map)[id] = {
          'ok': true,
          'code': 'failed',
          'passed': false,
        };
      } else {
        // Graded when the visitor pastes their chatbot's answer.
        (db['awaiting'] as Map)['${r['session_id']}'] = {
          'request': id,
          'summary': text,
        };
      }
    case 'switch_book':
      final book = find('books', 'isbn', r['isbn']);
      if (book != null) db['current'] = r['isbn'];
      answer(ok: book != null);
    case 'edit_book':
      final book = find('books', 'isbn', r['isbn'] ?? db['current']);
      for (final key in ['title', 'author', 'pages']) {
        if (book != null && r[key] != null) book[key] = r[key];
      }
      answer(ok: book != null, code: 'saved');
    case 'note':
      (db['notes'] as List)
        ..removeWhere((n) => (n as Map)['id'] == r['note_id'])
        ..add({...r, 'id': r['note_id']});
      answer(ok: true);
    case 'session_times':
      final session = find('sessions', 'id', r['session_id']);
      final start = DateTime.tryParse('${r['start']}');
      final end = DateTime.tryParse('${r['end']}');
      if (session == null || start == null || end == null) {
        answer(ok: false);
        return;
      }
      // A set time can only narrow the photos' span.
      final from = DateTime.parse('${session['started_at']}');
      final to = DateTime.parse('${session['ended_at']}');
      final a = start.isAfter(from) ? start : from;
      final b = end.isBefore(to) ? end : to;
      final pages =
          (session['end_page'] as int) - (session['start_page'] as int) + 1;
      session['started_at'] = a.toIso8601String();
      session['ended_at'] = b.toIso8601String();
      if (session['status'] == 'needs-quiz' &&
          b.difference(a).inSeconds < pages * secondsPerPage) {
        session['status'] = 'too-fast';
      }
      answer(ok: true, code: 'saved');
    default:
      answer(ok: false, code: 'not_here');
  }
}
