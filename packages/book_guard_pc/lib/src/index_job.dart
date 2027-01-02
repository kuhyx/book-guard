/// How far the index of a dropped book file is, for the app.
///
/// Each change goes into the state file at once, so the app sees it while the
/// run still goes on. Neither write takes the write lock: a book must not hold
/// up a photo. Two writers can at worst lose one step, and the next brings it
/// back.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// A file cannot be made into the text of a book; the message says why.
class BookFileError implements Exception {
  /// Creates it.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// The steps of a book file; the names go into the JSON.
enum IndexStage {
  /// It waits.
  uploaded,

  /// Its text is read.
  extracting,

  /// Its parts get their vectors.
  embedding,

  /// The index is there.
  done,

  /// It cannot be used.
  failed,
}

/// How often the progress is written at most.
const progressEvery = Duration(seconds: 1);

/// Writes it.
extension IndexJob on BookHome {
  /// Records how far the book file [name] is: the first and the last time, and
  /// between them at most every [progressEvery].
  void Function(int done, int total) indexProgress(String name) {
    final since = Stopwatch();
    return (done, total) {
      if (since.isRunning &&
          done > 0 &&
          done < total &&
          since.elapsed < progressEvery) {
        return;
      }
      since
        ..reset()
        ..start();
      writeIndexJob(name, IndexStage.embedding, progress: (done, total));
    };
  }

  /// Records the step of the book file [name]. A failure is only logged.
  void writeIndexJob(
    String name,
    IndexStage stage, {
    (int, int) progress = (0, 0),
    String error = '',
  }) {
    final (done, total) = progress;
    final job = {
      'file': name,
      'stage': stage.name,
      'done': done,
      'total': total,
      'error': error,
      'updated_at': '${Moment.utc(clock())}',
    };
    try {
      writeJson(indexJob, job, indent: 1);
      // Without a state file the pass writes one later. A new one with only
      // the job in it would show the app an empty state.
      if (!state.existsSync()) return;
      final shown = pythonJsonDecodeBytes(state.readAsBytesSync());
      if (shown is Map<String, Object?>) {
        writeJson(state, {...shown, 'index_job': job}, indent: 1);
      }
    } on FileSystemException catch (error) {
      warn('could not record the index job ($error)');
    } on FormatException catch (error) {
      warn('unreadable ${state.path} ($error); the job waits for the pass');
    }
  }

  /// Moves a book file that failed back to those that wait, and says what it
  /// did. If one with the same [name] waits already, that is a newer upload,
  /// and it wins. Throws a [BookFileError].
  String requeue(String name) {
    if (name.isEmpty || name.contains('/') || name.startsWith('.')) {
      throw BookFileError('${pythonReprOf(name)} is not a book file name');
    }
    final failed = File('$books/failed/$name');
    final reason = File('$books/failed/$name.txt');
    final waiting = File('$books/$name');
    final newer = waiting.existsSync();
    if (!newer && !(failed.existsSync() && isInside('$books/failed', failed))) {
      throw BookFileError('no failed book file named $name');
    }
    if (!newer) {
      failed.renameSync(waiting.path);
    } else if (failed.existsSync()) {
      failed.deleteSync();
    }
    if (reason.existsSync()) reason.deleteSync();
    writeIndexJob(name, IndexStage.uploaded);
    return newer
        ? '$name is already queued (a newer upload); it is indexed next'
        : '$name queued again';
  }

  /// Whether [file] really is in [folder], and no link leads out of it.
  bool isInside(String folder, File file) {
    try {
      return file.resolveSymbolicLinksSync().startsWith(
        '${Directory(folder).resolveSymbolicLinksSync()}/',
      );
    } on FileSystemException catch (error) {
      warn('cannot resolve ${file.path} ($error); skipping it');
      return false;
    }
  }
}
