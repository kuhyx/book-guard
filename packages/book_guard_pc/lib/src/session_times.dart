/// The times of a session that differ from those of its photos.
///
/// The reader can only make a session shorter: that makes the rule of time per
/// page stricter, and earns nothing. A longer one needs a signed row, which
/// only the command line writes.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:python_compat/python_compat.dart';

/// A start and a stop, by session.
typedef SessionTimes = Map<String, ({Moment? start, Moment? end})>;

/// The kind of a signed correction in the ledger.
const retimeKind = 'retime';

const _prefix = '$retimeKind:';

/// What the reader set.
extension SessionTimesFile on BookHome {
  /// Every session with times of its own; a broken file is none.
  SessionTimes loadTimes() {
    if (!sessionTimes.existsSync()) return {};
    final Object? raw;
    try {
      raw = pythonJsonDecodeBytes(sessionTimes.readAsBytesSync());
    } on Exception catch (error) {
      warn('ignoring unreadable ${sessionTimes.path} ($error)');
      return {};
    }
    return {
      if (raw is Map<String, Object?>)
        for (final MapEntry(key: id, value: row) in raw.entries)
          if (row is Map)
            id: (start: when(row['start']), end: when(row['end'])),
    };
  }

  /// A time that the app sent, or null.
  Moment? when(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    final at = Moment.tryParse(raw);
    if (at == null) warn('ignoring a session time that is not ISO: $raw');
    return at;
  }

  /// Every signed correction in [ledger].
  SessionTimes widened(Ledger ledger) => {
    for (final entry in ledger.ofKind(retimeKind))
      entry.id.startsWith(_prefix)
          ? entry.id.substring(_prefix.length)
          : entry.id: (
        start: when(entry.detail['start']),
        end: when(entry.detail['end']),
      ),
  };
}

/// Gives [session] the times of [times].
extension SetTimes on Session {
  /// Those of the reader, and only inside the photos.
  void narrow(SessionTimes times) {
    final set = times[id];
    if (set?.start case final at? when start.taken < at && at < end.taken) {
      started = at;
    }
    if (set?.end case final at? when startedAt < at && at < end.taken) {
      ended = at;
    }
  }

  /// The signed ones, as they are.
  void widen(SessionTimes times) {
    final set = times[id];
    started = set?.start ?? started;
    ended = set?.end ?? ended;
  }
}
