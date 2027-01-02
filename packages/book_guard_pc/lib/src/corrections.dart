/// Corrections of the times of a session, and starts without a photo.
///
/// The app can only make a session shorter, in a file without a signature. The
/// command line can make one longer or open one, with a reason and as a signed
/// row: nothing that the app or an edit of a file writes reaches that.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/session_times.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// A correction was refused; the message says why.
class Refused implements Exception {
  /// Creates it.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// Writes them.
extension Corrections on BookHome {
  /// The `session_times` request: makes one session shorter that has no verdict
  /// yet.
  Future<Response> setTimes(Map<String, Object?> request, DayPools pools) {
    final id = pythonStrOf(request['session_id'] ?? '');
    final (from, to) = (when(request['start']), when(request['end']));
    return exclusive(dataFolder, () async {
      final view = (await snapshot(pools)).sessionOf(id);
      if (view == null) return Response.no('no_session');
      if (view.verdicts.isNotEmpty) return Response.no('already_graded');
      final session = view.session;
      final (first, last) = (session.start.taken, session.end.taken);
      final start = from ?? session.startedAt;
      final end = to ?? session.endedAt;
      if (start < first || !(start < end) || end > last) {
        return Response.no(
          'outside_photos',
          data: {'first': clockOf(first), 'last': clockOf(last)},
        );
      }
      final needed = session.pages * minSecondsPerPage;
      if (end - start < Duration(seconds: needed)) {
        return Response.no(
          'too_short',
          data: {'pages': session.pages, 'minutes': needed ~/ 60},
        );
      }
      final times = loadTimes();
      times[id] = (
        start: start > first ? start : null,
        end: end < last ? end : null,
      );
      writeJson(sessionTimes, {
        for (final MapEntry(:key, :value) in times.entries)
          key: {'start': '${value.start ?? ''}', 'end': '${value.end ?? ''}'},
      }, indent: 1);
      return Response.ok(
        'times_set',
        data: {
          'start': clockOf(start),
          'end': clockOf(end),
          'minutes': (end - start).inMinutes,
        },
      );
    });
  }

  /// Records the session [id] as read from [start] to [end], or to its stop
  /// photo, and gives it as it now reads. Once a session, and never after a
  /// verdict. Throws [Refused].
  Future<String> widen(
    String id,
    Moment start,
    Moment? end,
    String reason,
    DayPools pools,
  ) => exclusive(dataFolder, () async {
    final view = (await snapshot(pools)).sessionOf(id);
    if (view == null) throw const Refused('No such session.');
    final why = pythonStrip(reason);
    if (why.isEmpty) throw const Refused('A reason is required.');
    final session = view.session;
    final stop = end ?? session.endedAt;
    final needed = session.pages * minSecondsPerPage;
    final name = '$retimeKind:$id';
    final refusal = view.verdicts.isNotEmpty
        ? 'This session was already graded.'
        : ledger.load().has(name)
        ? 'This session was already retimed.'
        : !(start < stop)
        ? 'The start must come before the end.'
        : stop - start < Duration(seconds: needed)
        ? '${session.pages} pages need at least ${needed ~/ 60} minutes.'
        : null;
    if (refusal != null) throw Refused(refusal);
    ledger.append(
      Entry(
        id: name,
        kind: retimeKind,
        day: isoDay(start.localDay),
        detail: {'start': '$start', 'end': '$stop', 'reason': why},
      ),
    );
    return 'p. ${session.start.page}-${session.end.page}: '
        '${clockOf(start)}-${clockOf(stop)} '
        '(${(stop - start).inMinutes} min)';
  });

  /// Records that the reading began on [page] at [at], and gives the start as
  /// the terminal shows it. Throws [Refused].
  Future<String> startByHand({
    required int page,
    required Moment at,
    required String reason,
    required DayPools pools,
    String? isbn,
  }) => exclusive(dataFolder, () async {
    final tap = Moment.local(at.at);
    final why = pythonStrip(reason);
    final refusal = _startRefusal(await snapshot(pools), page, tap);
    if (refusal != null) throw Refused(refusal);
    if (why.isEmpty) throw const Refused('A reason is required.');
    final book = ledger.load().bookAt(Moment.utc(clock()));
    ledger.append(
      Entry(
        id: '$startKind:$tap',
        kind: startKind,
        day: isoDay(tap.localDay),
        detail: {
          'page': '$page',
          'at': '$tap',
          'isbn': isbn == null || isbn.isEmpty ? book?.isbn ?? '' : isbn,
          'reason': why,
        },
      ),
    );
    return 'p. $page at ${_weekdays[tap.localDay.weekday - 1]} '
        '${clockOf(tap)}';
  });

  String? _startRefusal(Snapshot snap, int page, Moment at) {
    final now = Moment.local(clock());
    Session? last;
    for (final SessionView(:session) in snap.sessions) {
      if (last == null || session.endedAt > last.endedAt) last = session;
    }
    final floor = pageFloor(last);
    if (snap.book == null) return 'No book registered yet.';
    if (at > now) return '--at is in the future.';
    if (at.localDay != now.localDay) return '--at must be today.';
    if (last != null && !(at > last.endedAt)) {
      return "--at must come after the last session's stop "
          '(${clockOf(last.endedAt)}).';
    }
    if (page <= floor) return '--page must be above p. $floor.';
    return snap.openStart == null ? null : 'A start is already open.';
  }
}

/// The page that a new start must be above: the stop of the session before it.
/// A read in the app ends on the first page that was not read, so that page may
/// start the next one.
int pageFloor(Session? last) =>
    last == null ? 0 : (last.end.page ?? 0) - (last.estimated ? 1 : 0);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The time of [moment] on the clock of this PC, as `09:05`.
String clockOf(Moment moment) {
  final here = moment.at.toLocal();
  String two(int value) => '$value'.padLeft(2, '0');
  return '${two(here.hour)}:${two(here.minute)}';
}

/// Finds a session by its name.
extension SessionOf on Snapshot {
  /// The one with [id], if there is one.
  SessionView? sessionOf(String id) =>
      sessions.where((view) => view.session.id == id).firstOrNull;
}
