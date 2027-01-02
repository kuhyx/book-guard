/// The mark that the calls of Claude fail, so the app can say why it waits.
///
/// It goes with the first grade that comes through. The time that a usage
/// limit names is kept as `until`; after that the mark counts as gone.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// An outage that still goes on: when it began and, if known, when it ends.
typedef Outage = ({String since, String? until});

/// The outage of [home].
extension ClaudeOutage on BookHome {
  /// The outage at [now]; null if there is none. One that is over is removed.
  Outage? outage([DateTime? now]) {
    final flag = _flag();
    final since = flag?['since'];
    if (flag == null || since is! String) return null;
    final until = _until(flag['until']);
    if (until != null && !until.isAfter(now ?? clock())) {
      claudeOk();
      return null;
    }
    return (since: since, until: until == null ? null : '${flag['until']}');
  }

  /// Logs a call that failed, and marks the outage. The first failure sets
  /// `since`; a later one can only add the time at which the limit ends.
  void claudeFailed(String error, {DateTime? now}) {
    logError('claude', error);
    final at = Moment.local(now ?? clock());
    final live = outage(at.at);
    if (live?.until != null) return;
    final until = resetTime(error, at);
    if (until == null && live != null) return;
    try {
      writeJson(claudeDown, {
        'since': live?.since ?? at.inSeconds,
        'error': error,
        'until': ?until?.inSeconds,
      });
    } on FileSystemException catch (error) {
      warn('could not mark the Claude outage ($error)');
    }
  }

  /// A grade came through: the outage is over.
  void claudeOk() {
    try {
      claudeDown.deleteSync();
    } on PathNotFoundException {
      // The usual case: there was no outage to end.
      return;
    }
  }

  Map<String, Object?>? _flag() {
    if (!claudeDown.existsSync()) return null;
    try {
      final raw = pythonJsonDecodeBytes(claudeDown.readAsBytesSync());
      return raw is Map<String, Object?> ? raw : null;
    } on Exception catch (error) {
      warn('unreadable ${claudeDown.path} ($error)');
      return null;
    }
  }

  DateTime? _until(Object? raw) {
    if (raw is! String) return null;
    final until = pythonInstantOf(raw);
    if (until == null) warn("ignoring the outage's until $raw: no time");
    return until;
  }

  /// When the limit ends, by the words of the CLI: `resets 4:40pm
  /// (Europe/Warsaw)` is the next such time after [since], in that zone.
  ///
  /// Null for a text with a date or with no clear time: no end is better than
  /// a wrong one.
  Moment? resetTime(String error, Moment since) {
    final found = _resets.firstMatch(error);
    if (found == null) return null;
    var hour = int.parse(found[1]!);
    final minute = int.parse(found[2] ?? '0');
    final half = found[3]?.toLowerCase();
    if (half != null) {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (half == 'pm' ? 12 : 0);
    } else if (found[2] == null || hour >= 24) {
      return null;
    }
    if (minute >= 60) return null;
    final zone = found[4];
    if (zone != null && !File('/usr/share/zoneinfo/$zone').existsSync()) {
      warn('no reset time: unknown zone $zone');
      return null;
    }
    final day = _date(zone, ['-d', '@${since.epochSeconds}', '+%F']);
    for (final next in const ['', ' tomorrow']) {
      final text = _date(zone, [
        '-d',
        '$day $hour:$minute$next',
        '+%Y-%m-%dT%H:%M:%S%:z',
      ]);
      final at = Moment.tryParse(text);
      if (at == null || at > since) return at;
    }
    return null;
  }

  // Dart knows only the zone of this PC; `date` knows them all.
  String _date(String? zone, List<String> words) {
    final names = {'TZ': ?zone, 'LC_ALL': 'C'};
    return '${Process.runSync('date', words, environment: names).stdout}'
        .trim();
  }
}

final _resets = RegExp(
  r'\bresets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)?(?![\w:])'
  r'(?:\s*\(([A-Za-z_]+(?:/[A-Za-z0-9_+-]+)*)\))?',
  caseSensitive: false,
);
