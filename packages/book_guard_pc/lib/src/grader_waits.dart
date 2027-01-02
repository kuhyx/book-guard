/// How long a summary has waited for a grader that does not answer.
///
/// The clock of a session starts when its grading starts, and ends with its
/// grade. After [graderGrace] the summary counts without one, so an outage
/// never holds the reader for long.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// The clocks, in `grader_waits.json`.
extension GraderWaits on BookHome {
  /// Starts the clock of the session [id] if it does not run, and gives what is
  /// left of the grace: less than nothing once it is over.
  Future<Duration> startWait(String id) => exclusive(dataFolder, () async {
    final waits = _waits();
    final now = Moment.utc(clock());
    final first = waits[id];
    if (first == null) {
      waits[id] = '$now';
      _save(waits);
      return graderGrace;
    }
    return graderGrace - (now - Moment.parse(first));
  });

  /// What is left of it now; all of it before the clock runs.
  Duration waitLeft(String id) {
    final first = _waits()[id];
    return first == null
        ? graderGrace
        : graderGrace - (Moment.utc(clock()) - Moment.parse(first));
  }

  /// Forgets the clock of [id].
  Future<void> stopWait(String id) => exclusive(dataFolder, () async {
    final waits = _waits();
    if (waits.remove(id) != null) _save(waits);
  });

  void _save(Map<String, String> waits) =>
      writeJson(graderWaits, waits, indent: 1);

  // A broken file starts the wait again: that can only delay a credit.
  Map<String, String> _waits() {
    if (!graderWaits.existsSync()) return {};
    try {
      final raw = pythonJsonDecodeBytes(graderWaits.readAsBytesSync());
      return {
        if (raw is Map)
          for (final MapEntry(:key, :value) in raw.entries)
            '$key': pythonStrOf(value),
      };
    } on Exception catch (error) {
      warn('unreadable ${graderWaits.path} ($error); starting it again');
      return {};
    }
  }
}
