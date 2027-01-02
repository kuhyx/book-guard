/// The state as JSON for the app, written on every pass.
///
/// The app shows these fields and decides nothing itself. What each one means
/// is in `book_guard/_state_json.py`. The debts per day and the excused pages
/// are 0 since the resplit; the app still reads their keys.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/claude_outage.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/render.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';

/// How many photos the gallery has.
const _gallery = 40;

/// A photo that arrived so short ago is listed, even if it is an old one: the
/// phone would think that it never came.
const _late = Duration(days: 2);

final _unsafe = RegExp('[^A-Za-z0-9_-]');

/// The name of the file of the session [id] on the share.
String sessionFileName(String id) => '${id.replaceAll(_unsafe, '_')}.json';

/// The name of the small copy of a photo; [filed] begins with its hash.
String thumbName(String filed) => '${cutHash(filed)}.jpg';

/// The part of a hash that a file name begins with.
String cutHash(String sha) => sha.length < 12 ? sha : sha.substring(0, 12);

/// Makes the JSON.
extension StateJson on BookHome {
  /// The index of the book file of [isbn].
  File bookIndex(String isbn) => File('$data/books/$isbn.sqlite');

  /// How far the index of the last book file is; null if none was made.
  Map<String, Object?>? loadIndexJob() {
    if (!indexJob.existsSync()) return null;
    try {
      final raw = pythonJsonDecodeBytes(indexJob.readAsBytesSync());
      return raw is Map<String, Object?> ? raw : null;
    } on Exception catch (error) {
      warn('unreadable index job ($error); showing none');
      return null;
    }
  }

  /// All that the app shows of [snap].
  Map<String, Object?> stateJson(Snapshot snap) {
    final Snapshot(:book, :pace, :today, openStart: start) = snap;
    final now = Moment.utc(clock());
    final down = outage(now.at);
    final plan = pace.plan;
    return {
      'schema': 1,
      'generated_at': '$now',
      'today': isoDay(today),
      'locked': snap.verdict.locked,
      'reason': snap.verdict.reason,
      'sick_today': snap.sickToday,
      'focus_name': snap.focus,
      'book': book == null
          ? null
          : {
              'isbn': book.isbn,
              'title': book.title,
              'author': book.author,
              'pages': book.pages,
              'has_file': bookIndex(book.isbn).existsSync(),
              'chapters': [
                for (final (:start, :title) in book.chapters)
                  {'start': start, 'title': title},
              ],
              'chapter': snap._chapter,
              'latest_page': snap.latestPage,
              'ebook': _withPictures(book.isbn),
            },
      'pace': {
        'month': isoDay(today).substring(0, 7),
        'target': plan.target,
        'pages': plan.pages,
        'required': plan.line,
        'behind': pace.behind,
        'carried_debt': plan.carriedDebt,
        'carried_credit': plan.carriedCredit,
        'finished_books': pace.finishedBooks,
        'pages_today': pace.pagesToday,
        'passed_today': pace.passedToday,
        'days_left': pace.daysLeft,
        'debt_per_day': 0,
        'debt_days_left': 0,
        'debt_unplaced': pace.unplaced,
        'today_required': pace.bonusAt,
        'today_quota': pace.required,
        'bonus_today': pace.bonus,
        'excused': 0,
        'daily': true,
      },
      'open_start': start == null
          ? null
          : {
              'page': start.page,
              'taken_at': '${start.taken}',
              'sha': start.sha,
              'manual': start.name == PhotoWord.manualStart,
            },
      'todo': snap.todoLines,
      'sessions': [for (final view in snap.sessions) _sessionRow(view)],
      'escapes_left': snap.escapesLeft,
      'photos': _photoRows(now),
      'claude_down_since': down?.since,
      'claude_down_until': down?.until,
      'index_job': loadIndexJob(),
      'pace_inputs': paceInputs(ledger.load(), today, snap.off),
    };
  }

  // The pictures of the book, if its list was made for the same text.
  Map<String, Object?>? _withPictures(String isbn) {
    final info = ebookInfo(isbn);
    final name = '$isbn.images.json';
    final file = File('$ebooks/$name');
    if (info == null || !file.existsSync()) return info;
    try {
      final listed = pythonJsonDecodeBytes(file.readAsBytesSync());
      if (listed
          case {'images': final List<Object?> images, 'text_sha': final sha}
          when images.isNotEmpty && sha == info['text_sha']) {
        final bytes = utf8.encode(pythonJsonEncode(images));
        return {
          ...info,
          'images': 'ebooks/$name',
          'images_sha': '${sha256.convert(bytes)}',
        };
      }
    } on Exception catch (error) {
      warn('unreadable list of pictures ${file.path} ($error)');
    }
    return info;
  }

  List<Map<String, Object?>> _photoRows(Moment now) {
    String when(PhotoRecord photo) =>
        photo.takenAt.isEmpty ? photo.uploadedAt : photo.takenAt;
    final order = loadPhotos().values.indexed.toList()
      ..sort((one, other) {
        final byTime = when(other.$2).compareTo(when(one.$2));
        return byTime != 0 ? byTime : one.$1.compareTo(other.$1);
      });
    return [
      for (final (place, (_, photo)) in order.indexed)
        if (place < _gallery || now - Moment.parse(photo.uploadedAt) <= _late)
          {
            'name': photo.name,
            'file': 'processed/${cutHash(photo.sha)}-${photo.name}',
            'thumb': 'thumbs/${thumbName(photo.sha)}',
            'kind': photo.kind,
            'page': photo.page,
            'status': photo.status,
            'reason': photo.reason,
            'pencil_page': photo.pencilPage,
            'taken_at': when(photo),
          },
    ];
  }
}

/// Where the reader is.
extension LatestPage on Snapshot {
  /// The newest page of the book being read.
  int? get latestPage {
    final seen = [
      for (final view in sessions)
        if (book != null && view.book?.isbn == book!.isbn)
          (view.session.end.taken, view.session.shownEnd),
      if (openStart case final start?) (start.taken, start.page),
    ];
    (Moment, int)? newest;
    for (final (at, page) in seen) {
      if (page == null || page == 0) continue;
      final order = newest == null ? 1 : at.compareTo(newest.$1);
      if (order > 0 || (order == 0 && page > newest!.$2)) newest = (at, page);
    }
    return newest?.$2;
  }

  Map<String, Object?>? get _chapter {
    final found = switch ((book, latestPage)) {
      (final book?, final page?) => book.chapterAt(page),
      _ => null,
    };
    if (found == null) return null;
    final (number, chapter) = found;
    return {
      'number': number,
      'of': book!.chapters.length,
      'title': chapter.title,
    };
  }
}

Map<String, Object?> _sessionRow(SessionView view) {
  final session = view.session;
  return {
    'id': session.id,
    'start_page': session.start.page,
    'end_page': session.shownEnd,
    'check_page': session.checkPage,
    'pages': session.pages,
    'source': session.estimated ? 'ebook' : 'photos',
    'estimated': session.estimated,
    'minutes': session.minutes,
    'started_at': '${session.startedAt}',
    'ended_at': '${session.endedAt}',
    'photo_start': '${session.start.taken}',
    'photo_end': '${session.end.taken}',
    'status': view.status,
    'book': view.book?.title ?? '',
    'detail': 'sessions/${sessionFileName(session.id)}',
    'retry': _retry(view),
  };
}

// What the grader said of a summary that must be written again.
Map<String, Object?>? _retry(SessionView view) {
  final last = view.lastVerdict;
  if (last == null || view.status != SessionState.needsQuiz) return null;
  final Entry(:detail) = last;
  return {
    'feedback': detail['feedback'] ?? '',
    'summary': detail['summary'] ?? '',
    'missing': [
      for (final topic in (detail['missing'] ?? '').split('\n'))
        if (topic.isNotEmpty) topic,
    ],
    'graded_at': last.createdAt,
  };
}

/// What the app needs to work out any day itself: the pages by day, the days
/// off to the end of next year, and the rules.
Map<String, Object?> paceInputs(Ledger rows, DateTime today, DaysOff off) {
  final first = readingRules.monthlyGoalStart;
  final last = utcDay(today.year + 1, 12, 31);
  bool inside(DateTime day) => !day.isBefore(first) && !day.isAfter(last);
  Map<String, int> byName(Map<DateTime, int> pages) => {
    for (final day in pages.keys.toList()..sort()) isoDay(day): pages[day]!,
  };
  List<String> names(Set<DateTime> days) =>
      [...days.where(inside).map(isoDay)]..sort();
  return {
    'today': isoDay(today),
    'rules': _rules,
    'credits': byName({
      for (final MapEntry(key: day, value: pages) in rows.creditsByDay.entries)
        if (!day.isBefore(first)) day: pages,
    }),
    'free_days': names(off.free),
    'sick_days': names(off.sick),
    'eased': byName(rows.easedDays),
  };
}

final Map<String, Object?> _rules = {
  'pace_start': isoDay(readingRules.paceStart),
  'monthly_goal_start': isoDay(readingRules.monthlyGoalStart),
  'monthly_pages': readingRules.monthlyPages,
  'monthly_goals': readingRules.monthlyGoals,
  'quota_switch': isoDay(readingRules.quotaSwitch),
  'resplit': isoDay(readingRules.resplit),
  'bank': isoDay(readingRules.bank),
  'workday_pages': readingRules.workdayPages,
  'offday_pages': readingRules.offdayPages,
  'workdays': [...readingRules.workdays]..sort(),
  'midweek_days': [...readingRules.midweekDays]..sort(),
  'weekend_days': [...readingRules.weekendDays]..sort(),
  'midweek_weight': readingRules.midweekWeight,
  'edge_weight': readingRules.edgeWeight,
  'weekend_weight': readingRules.weekendWeight,
  'weekend_cap': readingRules.weekendCap,
};
