/// Takes in the book files: each becomes the index of a registered book.
///
/// A file comes with `book-guard attach FILE`, or is dropped into
/// `Reading/books/`. This is a job of its own, so that a photo never waits for
/// a book. It writes no row of the ledger, so it never takes the write lock.
library;

import 'dart:io';

import 'package:book_guard_pc/src/being_written.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/book_text.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/index_job.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// The lock of a run that makes an index.
const indexLock = 'index';
const _uploadPoll = Duration(seconds: 1);
// One run waits this long for an upload; a longer one starts the unit again as
// it ends.
const _uploadPatience = Duration(minutes: 2);

String _nameOf(File file) => file.path.split('/').last;

/// Takes them in.
extension BookFiles on BookHome {
  /// Makes the index of [isbn], or of the book being read, from [source], and
  /// says what it did. Throws a [BookFileError].
  ///
  /// The app is told each step. A run that ends in any other way than well is
  /// told too, as the app would show a step for ever.
  Future<String> attach(
    File source, {
    required Embed embed,
    String? isbn,
  }) async {
    final name = _nameOf(source);
    void failed(String why) =>
        writeIndexJob(name, IndexStage.failed, error: '$name: $why');
    try {
      writeIndexJob(name, IndexStage.extracting);
      final book = isbn ?? ledger.load().books.lastOrNull?.isbn;
      if (book == null) {
        throw const BookFileError(
          'register the book first, then attach its file',
        );
      }
      final text = await bookText(source);
      final stored = File('$data/books/$book${suffixOf(name)}');
      stored.parent.createSync(recursive: true);
      if (!stored.existsSync() ||
          !FileSystemEntity.identicalSync(source.path, stored.path)) {
        source.copySync(stored.path);
      }
      final parts = await buildIndex(
        book,
        text,
        source: name,
        embed: embed,
        progress: indexProgress(name),
      );
      writeIndexJob(name, IndexStage.done, progress: (parts, parts));
      final size = '${text.runes.length}'.replaceAllMapped(
        RegExp(r'\B(?=(?:\d{3})+$)'),
        (_) => ',',
      );
      return 'Attached $name: $size characters, $parts passages indexed';
    } on BookFileError catch (error) {
      failed('$error');
      rethrow;
    } on Object catch (error) {
      failed('indexing crashed (${error.runtimeType}: $error)');
      rethrow;
    }
  }

  /// The book files that wait, in the order they are taken.
  List<File> get waitingBooks {
    final folder = Directory(books);
    if (!folder.existsSync()) return [];
    return [
      for (final file in folder.listSync())
        if (FileSystemEntity.isFileSync(file.path) && isBookFile(file.path))
          File(file.path),
    ]..sort((a, b) => compareByCodePoint(a.path, b.path));
  }

  /// Takes in each file that waits, and says what became of it.
  ///
  /// It is moved to `books/done/`, or to `books/failed/` with the reason beside
  /// it. One that is still written stays: its first half would be a broken
  /// book or, worse, a whole short one.
  Future<List<String>> attachDropped({required Embed embed}) async {
    final said = <String>[];
    for (final file in waitingBooks) {
      if (!isInside(books, file) || beingWritten(file, warn: warn)) continue;
      final name = _nameOf(file);
      writeIndexJob(name, IndexStage.uploaded);
      var folder = '$books/done';
      try {
        said.add(await attach(file, embed: embed));
      } on BookFileError catch (error) {
        warn('could not attach $name: $error');
        said.add('$name: $error');
        folder = '$books/failed';
        Directory(folder).createSync(recursive: true);
        File('$folder/$name.txt').writeAsStringSync('${said.last}\n');
      }
      Directory(folder).createSync(recursive: true);
      file.renameSync('$folder/$name');
    }
    return said;
  }

  /// Tells the app that the next file waits, and says whether one does.
  ///
  /// It is told once for each file: if the unit never runs, the app has to see
  /// that nothing happens. A run that goes on tells its own steps.
  Future<bool> markWaiting() async {
    final next = waitingBooks.firstOrNull;
    if (next == null) return false;
    final job = loadIndexJob() ?? const {};
    final stage = job['stage'];
    if (stage == IndexStage.extracting.name ||
        stage == IndexStage.embedding.name) {
      return true;
    }
    final name = _nameOf(next);
    if (job['file'] == name && stage == IndexStage.uploaded.name) return true;
    await tryExclusive(dataFolder, indexLock, () async {
      writeIndexJob(name, IndexStage.uploaded);
    }, warn: warn);
    return true;
  }

  /// Takes in every file until none waits; null if another run does it.
  ///
  /// An upload starts the unit as it begins, and systemd drops a start while
  /// the unit runs. So a file that is still written is waited for here.
  Future<List<String>?> indexBooks({required Embed embed}) async {
    final said = <String>[];
    final mine = await tryExclusive(dataFolder, indexLock, () async {
      final waited = Stopwatch();
      while (true) {
        // Asked first: an upload that ends in between is taken in now.
        final uploading = waitingBooks.any(
          (file) => beingWritten(file, warn: warn),
        );
        final some = await attachDropped(embed: embed);
        said.addAll(some);
        if (some.isNotEmpty) continue;
        if (!uploading || waited.elapsed > _uploadPatience) return;
        waited.start();
        await Future<void>.delayed(_uploadPoll);
      }
    }, warn: warn);
    return mine ? said : null;
  }
}
