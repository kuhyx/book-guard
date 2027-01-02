/// Where the files are and what the clock says, for every part of the PC side.
library;

import 'dart:io';

import 'package:book_guard_pc/src/ledger.dart';
import 'package:gatelock/gatelock.dart';

/// The places of one book-guard, with the clock and the key.
class BookHome {
  /// Creates it; tests pass folders of their own and a clock that stands.
  new({
    required this.data,
    required this.reading,
    required this.morningSession,
    required this.nightLockdown,
    required this.pageTruth,
    File? keyFile,
    this.clock = DateTime.now,
    this.warn = warnOnStderr,
  }) : keyFile = keyFile ?? File('/etc/workout-locker/hmac.key');

  /// All under [root], for a demo or a test: nothing of it is the real one but
  /// the key.
  factory sandbox(
    String root, {
    File? keyFile,
    DateTime Function() clock = DateTime.now,
    GateLog warn = warnOnStderr,
  }) => BookHome(
    data: '$root/data',
    reading: '$root/Reading',
    morningSession: File('$root/morning_session.json'),
    nightLockdown: File('$root/locked_at_epoch'),
    pageTruth: '$root/page_truth',
    keyFile: keyFile,
    clock: clock,
    warn: warn,
  );

  /// Those of who runs this, or the sandbox that `BOOK_GUARD_ROOT` names.
  factory ofUser({
    Map<String, String>? environment,
    GateLog warn = warnOnStderr,
  }) {
    final names = environment ?? Platform.environment;
    final root = names['BOOK_GUARD_ROOT'] ?? '';
    if (root.isNotEmpty) return BookHome.sandbox(root, warn: warn);
    final home = names['HOME'] ?? '';
    if (home.isEmpty) throw StateError('HOME is not set');
    return BookHome(
      data: '$home/.local/share/book_guard',
      reading: '$home/data/cloud/Reading',
      morningSession: defaultMorningSessionFile(),
      nightLockdown: File(kNightLockdownStamp),
      pageTruth: '$home/data/book-guard_binaries/page_truth',
      warn: warn,
    );
  }

  /// The same files with a clock that stands at [moment].
  BookHome at(DateTime moment) => BookHome(
    data: data,
    reading: reading,
    morningSession: morningSession,
    nightLockdown: nightLockdown,
    pageTruth: pageTruth,
    keyFile: keyFile,
    clock: () => moment,
    warn: warn,
  );

  /// The folder of the private state.
  final String data;

  /// The folder that the phone uploads into, over WebDAV.
  final String reading;

  /// The key that the lock apps share.
  final File keyFile;

  /// wake-alarm's signed morning.
  final File morningSession;

  /// night-lockdown's stamp: no lock comes after tonight's.
  final File nightLockdown;

  /// The labelled page photos that the page reader is checked with.
  final String pageTruth;

  /// The time now.
  final DateTime Function() clock;

  /// Where a warning goes.
  final GateLog warn;

  /// The folder of the state, where the locks are too.
  Directory get dataFolder => Directory(data);

  /// The signed ledger; screen-locker and steam-backlog-enforcer read it too.
  LedgerFile get ledger =>
      LedgerFile(File('$data/ledger.json'), keyFile, clock: clock, warn: warn);

  /// What each photo was read as.
  File get photos => File('$data/photos.json');

  /// What each ISBN lookup found.
  File get isbnCache => File('$data/isbn_cache.json');

  /// When each source of a lookup was asked, and until when it wants quiet.
  File get lookupSources => File('$data/lookup_sources.json');

  /// The key of Google Books, one line; none is fine.
  File get googleKey => File('$data/google_books_api_key');

  /// There while the calls of Claude fail.
  File get claudeDown => File('$data/claude_down.json');

  /// The times that the reader narrowed, by session.
  File get sessionTimes => File('$data/session_times.json');

  /// How far the index of the last book file is.
  File get indexJob => File('$data/index_job.json');

  /// Since when each summary waits for a grader, by session.
  File get graderWaits => File('$data/grader_waits.json');

  /// The reader's notes by book.
  File get notes => File('$data/notes.json');

  /// Every summary in full; the ledger keeps 1000 signs.
  File get summaries => File('$data/summaries.json');

  /// The page map of each book.
  String get ebookMaps => '$data/ebook_maps';

  /// The sessions read in the app.
  File get ebookSessions => File('$data/ebook_sessions.json');

  /// The bug reports, each with its photo.
  String get reports => '$data/reports';

  /// Every failure, of the phone and the PC, one JSON object a line.
  File get errorLog => File('$reading/logs/errors.jsonl');

  /// What the app did with each photo.
  File get phoneEvents => File('$reading/logs/phone-events.jsonl');

  /// The bug reports as they were uploaded.
  String get uploadedReports => '$reading/logs/reports';

  /// The phone's failures, one file each, until they are in [errorLog].
  String get phoneLogs => '$reading/logs/phone';

  /// Where a new photo arrives.
  String get inbox => '$reading/inbox';

  /// Where a photo goes when it was read.
  String get processed => '$reading/processed';

  /// Small copies of those, for the app.
  String get thumbs => '$reading/thumbs';

  /// One file a session, for the app.
  String get sessions => '$reading/sessions';

  /// Where the app puts a request.
  String get requests => '$reading/requests';

  /// Where its answer goes.
  String get responses => '$reading/responses';

  /// Where a book file is dropped.
  String get books => '$reading/books';

  /// The text and page map of each book, for the app.
  String get ebooks => '$reading/ebooks';

  /// What the app shows.
  File get state => File('$reading/state.json');

  /// Every book with its sessions, summaries and notes, for the app.
  File get library => File('$reading/library.json');

  /// What to do next, for a person.
  File get next => File('$reading/NEXT.txt');
}
