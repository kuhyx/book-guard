/// The JSON files that the Python twin reads and writes too.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';

/// A state file is there, but it is not what it should be.
///
/// Never taken as empty: a ledger read as "no entries" would erase every
/// credit.
class CorruptFileError implements FormatException {
  /// Creates it.
  const new(this.message);

  @override
  final String message;

  @override
  int? get offset => null;

  @override
  Object? get source => null;

  @override
  String toString() => message;
}

/// Writes [value] as `json.dump` does, in one step.
void writeJson(File file, Object? value, {int? indent}) =>
    writeText(file, pythonJsonEncode(value, indent: indent));

/// Writes [text] in one step: a reader sees the old file or the new one,
/// never a half.
void writeText(File file, String text) {
  file.parent.createSync(recursive: true);
  final next = File('${file.path}.$pid.tmp');
  try {
    next.writeAsStringSync('');
    // As Python's NamedTemporaryFile: only the owner may read it.
    Process.runSync('chmod', ['600', next.path]);
    next
      ..writeAsStringSync(text, flush: true)
      ..renameSync(file.path);
  } finally {
    if (next.existsSync()) next.deleteSync();
  }
}
