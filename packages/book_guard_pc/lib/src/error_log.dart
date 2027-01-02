/// The one log of all that went wrong, on the phone and on the PC.
///
/// `Reading/logs/errors.jsonl`, one JSON object a line, the newest last.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// The host of an entry of this PC; the phone's own say `phone`.
const pcHost = 'pc';

/// Adds lines to the logs of [home].
extension ErrorLog on BookHome {
  /// Adds [entry] to the error log, or with [events] to the phone's events.
  void appendEntry(Map<String, Object?> entry, {bool events = false}) {
    final file = events ? phoneEvents : errorLog;
    file.parent.createSync(recursive: true);
    final line = pythonJsonEncode(entry, sortKeys: true, ascii: false);
    file.writeAsStringSync('$line\n', mode: FileMode.append);
  }

  /// Adds one failure of the PC. A log that cannot be written stops no run.
  void logError(
    String stage,
    String error, [
    Map<String, Object?> detail = const {},
  ]) {
    try {
      appendEntry({
        'at': Moment.local(clock()).inSeconds,
        'host': pcHost,
        'stage': stage,
        'error': error,
        ...detail,
      });
    } on FileSystemException catch (error) {
      warn('could not write ${errorLog.path} ($error)');
    }
  }
}
