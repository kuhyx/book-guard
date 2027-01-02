/// One file a session for the app: its photos, what they say, the summary and
/// the answer of the grader. The state holds only a line of each, so it stays
/// small.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/summaries.dart';
import 'package:python_compat/python_compat.dart';

/// Where a photo and its small copy are on the share; null if no photo shows
/// it, as for a tap in the app or a start by hand.
Map<String, Object?>? photoRef(String role, PhotoRecord? photo) {
  if (photo == null ||
      photo.kind == 'ebook' ||
      photo.name == PhotoWord.manualStart) {
    return null;
  }
  return {
    'role': role,
    'page': photo.page,
    'file': 'processed/${cutHash(photo.sha)}-${photo.name}',
    'thumb': 'thumbs/${thumbName(photo.sha)}',
  };
}

/// The photos of [session] with their roles.
List<(String, PhotoRecord?)> rolesOf(Session session) => [
  ('start', session.start),
  ('end', session.end),
  ('check', session.check),
];

/// The pages and times of [session].
Map<String, Object?> sessionNumbers(Session session) => {
  'start_page': session.start.page,
  'end_page': session.shownEnd,
  'pages': session.pages,
  'minutes': session.minutes,
  'started_at': '${session.startedAt}',
  'ended_at': '${session.endedAt}',
  'source': session.estimated ? 'ebook' : 'photos',
  'estimated': session.estimated,
};

/// All that the history shows of one session.
Map<String, Object?> sessionDetail(SessionView view, Map<String, String> full) {
  final session = view.session;
  final last = view.lastVerdict;
  return {
    'id': session.id,
    'book': view.book?.title ?? '',
    ...sessionNumbers(session),
    'status': view.status,
    'photos': [
      for (final (role, photo) in rolesOf(session))
        if (photoRef(role, photo) case final ref?)
          {...ref, 'taken_at': photo!.takenAt, 'text': photo.text},
    ],
    'summary': last == null ? '' : summaryOf(last, full),
    'feedback': last?.detail['feedback'] ?? '',
  };
}

/// Writes them.
extension SessionFiles on BookHome {
  /// Writes the file of each session of [snap] that changed.
  void writeSessionFiles(Snapshot snap) {
    final full = loadSummaries();
    for (final view in snap.sessions) {
      final file = File('$sessions/${sessionFileName(view.session.id)}');
      writeIfChanged(file, sessionDetail(view, full));
    }
  }

  /// Writes [value], unless [file] has it; a failure is only logged.
  void writeIfChanged(File file, Object? value) {
    try {
      final text = pythonJsonEncode(value, indent: 1);
      if (file.existsSync() && pythonReadText(file.path) == text) return;
      writeText(file, text);
    } on Exception catch (error) {
      warn('could not write ${file.path}: $error');
    }
  }
}
