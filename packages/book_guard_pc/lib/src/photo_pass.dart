/// One pass over what the phone uploaded: photos first, then requests.
library;

import 'dart:async';
import 'dart:io';

import 'package:book_guard_pc/src/app_requests.dart';
import 'package:book_guard_pc/src/bonus.dart';
import 'package:book_guard_pc/src/book_files.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_credit.dart';
import 'package:book_guard_pc/src/ebook_files.dart';
import 'package:book_guard_pc/src/ebook_pictures.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/inbox.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/phone_logs.dart';
import 'package:book_guard_pc/src/pictos.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/requests.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/units.dart';
import 'package:book_guard_pc/src/write_lock.dart';

// A pass waits this long for uploads; the timer takes what comes later.
const _settlePatience = Duration(minutes: 2);

/// Shows a desktop message.
typedef Notify = Future<void> Function(String body, String icon);

/// The pass.
class PhotoPass {
  /// Creates it.
  const new(
    this.app, {
    required this.readers,
    required this.embed,
    required this.notify,
    this.pause = Future<void>.delayed,
  });

  /// Answers the requests.
  final AppRequests app;

  /// Read the photos.
  final PhotoReaders readers;

  /// Makes the vectors of texts.
  final Embed embed;

  /// Shows what is next.
  final Notify notify;

  /// Waits for an upload.
  final Future<void> Function(Duration time) pause;

  /// Runs it, and waits for photos that still arrive, unless [settle] is off.
  /// With [now] the photos are read as at that time, and nothing is waited for.
  Future<(InboxResult, Snapshot)> run({
    DateTime? now,
    bool settle = true,
  }) async {
    final home = app.grader.home;
    final pools = app.grader.pools;
    home
      ..mergePhone()
      ..mergeReports();
    final inbox = now == null ? home : home.at(now);
    Future<InboxResult> read() =>
        exclusive(home.dataFolder, () => inbox.readInbox(readers));
    final result = await read();
    // A file that arrives during this run does not start another one.
    var waited = Duration.zero;
    while (settle &&
        now == null &&
        home.photosArriving > 0 &&
        waited < _settlePatience) {
      await pause(uploadSettle);
      waited += uploadSettle;
      result.add(await read());
    }
    for (final isbn in result.isbns) {
      home.warn((await app.register(isbn)).line);
    }
    for (final chapters in result.contents) {
      home.warn(await home.addChapters(chapters));
    }
    // Outside the write lock: each handler takes it for itself.
    await home.answerRequests(
      app.handlers,
      (type) => !gradedRequests.contains(type),
    );
    for (final row in await home.creditReads(pools)) {
      home.warn('${row.day}: read in the app, ${row.amount} pages credited');
    }
    if (await home.markWaiting()) await app.kick(Unit.indexing);
    if (await home.autoGrant(pools) case final grant?) {
      home.warn('${grant.day}: today asks no pages, bonus granted');
    }
    final snap = await home.snapshot(pools);
    await home.publish(snap);
    // After the photos are out, as a new page moves the map. A book in another
    // language needs the model, and that is the work of the index unit.
    var byMeaning = false;
    if (await home.refreshEbook(embed: embed, later: () => byMeaning = true)) {
      await home.publish(snap);
    }
    if (byMeaning || home.picturesWait) await app.kick(Unit.indexing);
    if (result.read.isNotEmpty) await notify(snap.toastBody, snap.toastIcon);
    if (home.pendingKinds.any(gradedRequests.contains)) {
      await app.kick(Unit.grading);
    }
    await app.kick(Unit.syncing);
    return (result, snap);
  }
}

/// What the terminal, the pass and the lock window do.
extension Actions on BookHome {
  /// Adds [chapters], read from a photo, to those of the current book.
  Future<String> addChapters(List<Chapter> chapters) =>
      exclusive(dataFolder, () async {
        final book = ledger.load().books.lastOrNull;
        if (book == null) {
          return 'contents photo read, but no book is registered to attach it '
              'to';
        }
        final merged = normaliseChapters([
          for (final (:start, :title) in [...book.chapters, ...chapters])
            [start, title],
        ]);
        register(
          isbn: book.isbn,
          title: book.title,
          author: book.author,
          pages: book.pages,
          chapters: merged,
        );
        return '${book.label}: ${merged.length} chapters';
      });

  /// Spends an escape on today: no lock, but the pages are still owed.
  /// Gives the code of why not, or null.
  Future<String?> escapeToday(Snapshot snap, String typed) async {
    if (snap.escapesLeft <= 0) return 'no_escapes_left';
    final words = typed.split(RegExp(r'\s+')).where((one) => one.isNotEmpty);
    if (words.join(' ') != escapePhrase) return 'wrong_phrase';
    final day = snap.today.toIso8601String().substring(0, 10);
    await exclusive(
      dataFolder,
      () async =>
          ledger.append(Entry(id: 'escape:$day', kind: Kind.escape, day: day)),
    );
    return null;
  }
}

/// A [Notify] through `notify-send`, which can hang: then it is left out.
Notify notifyWith(void Function(String message) warn) => (body, icon) async {
  if (body.isEmpty) return;
  try {
    final sent = await Process.start('notify-send', [
      '-i',
      icon,
      Picto.book.glyph,
      body,
    ]);
    unawaited(sent.stdout.drain<void>());
    unawaited(sent.stderr.drain<void>());
    await sent.exitCode.timeout(
      const Duration(milliseconds: 900),
      onTimeout: () {
        sent.kill(ProcessSignal.sigkill);
        warn('desktop toast skipped: no answer');
        return -1;
      },
    );
  } on ProcessException catch (error) {
    warn('desktop toast skipped: $error');
  }
};
