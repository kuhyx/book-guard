/// What the app uploads for the logs of this PC, taken in on every pass.
///
/// The phone cannot add a line to a file over WebDAV, so it uploads one file
/// an entry. Those with `"level": "event"` are no failures but the steps of a
/// photo, so that one that never arrived still leaves a trail.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:python_compat/python_compat.dart';

const _longest = 64000;
const _phone = 'phone';

/// Takes them in.
extension PhoneLogs on BookHome {
  /// Moves the entries of the phone into the logs; gives their number.
  int mergePhone() {
    var merged = 0;
    for (final file in _notesIn(phoneLogs)) {
      if (_read(file) case (:final value)?) {
        if (value is Map<String, Object?>) {
          appendEntry({
            'host': _phone,
            ...value,
          }, events: value['level'] == 'event');
          merged++;
        }
        file.deleteSync();
      }
    }
    return merged;
  }

  /// Files the reports "this should not have failed"; gives their number.
  ///
  /// Each is a photo and a note, and the note comes last, so a note means that
  /// both are there. Both leave the share, and the log gets a line.
  int mergeReports() {
    var filed = 0;
    for (final note in _notesIn(uploadedReports)) {
      final read = _read(note);
      if (read == null) continue;
      Directory(reports).createSync(recursive: true);
      final name = note.uri.pathSegments.last;
      final stem = name.substring(0, name.length - '.json'.length);
      final image = File('${note.parent.path}/$stem.jpg');
      if (image.existsSync()) image.renameSync('$reports/$stem.jpg');
      note.renameSync('$reports/$name');
      final fields = switch (read.value) {
        final Map<String, Object?> row => row,
        _ => const <String, Object?>{},
      };
      appendEntry({
        'host': _phone,
        ...fields,
        'at': Moment.local(clock()).inSeconds,
        'stage': 'bug-report',
        'error': fields.containsKey('failure')
            ? pythonStrOf(fields['failure'])
            : 'reported by the reader',
        'report': '$reports/$name',
      });
      filed++;
    }
    return filed;
  }

  List<File> _notesIn(String folder) {
    final place = Directory(folder);
    if (!place.existsSync()) return const [];
    return [
      for (final file in place.listSync())
        if (file is File && file.path.endsWith('.json')) file,
    ]..sort((one, other) => one.path.compareTo(other.path));
  }

  // What [file] holds; one that cannot be read is dropped, and gives null.
  ({Object? value})? _read(File file) {
    try {
      final text = cut(pythonReadText(file.path) ?? '', _longest);
      return (value: pythonJsonDecode(text));
    } on Exception catch (error) {
      warn('dropping unreadable ${file.path} ($error)');
      if (file.existsSync()) file.deleteSync();
      return null;
    }
  }
}
