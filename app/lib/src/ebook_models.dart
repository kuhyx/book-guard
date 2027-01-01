import 'package:book_guard_app/src/ebook_map.dart';
import 'package:book_guard_app/src/ebook_picture.dart';
import 'package:book_guard_app/src/session_info.dart';

/// A downloaded ebook: the served text, its page map and its pictures.
class Ebook {
  /// Creates an ebook.
  const new(this.map, this.text, {this.pictures = const []});

  /// The PC's page map.
  final EbookMap map;

  /// The text, exactly as the PC slices it (offsets are shared).
  final String text;

  /// The pictures' places; their bytes are loaded when they are shown.
  final List<BookPicture> pictures;
}

/// The longest break between two reads the PC still joins into one session
/// (`JOIN_GAP` in `book_guard/_ebook_credit.py`).
const joinGap = Duration(minutes: 10);

/// The longest wall-clock span a session may have (`MAX_SESSION` on the PC).
const maxSession = Duration(hours: 6);

/// What the reads joined to a new one already add up to.
typedef ReadBefore = ({int pages, int seconds});

/// Reading started in the app (by opening the reader): kept on the device
/// at once, so killing or restarting the app in between changes nothing.
class ReadingStart {
  /// Creates a start.
  const new({
    required this.id,
    required this.isbn,
    required this.offset,
    required this.startedAt,
    required this.textSha,
    this.before = (pages: 0, seconds: 0),
    this.pausedAt,
  });

  /// Parses the stored form; null if it is not one.
  static ReadingStart? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final at = DateTime.tryParse('${json['started_at']}');
    final offset = json['offset'];
    if (at == null || offset is! int) return null;
    return ReadingStart(
      id: '${json['id']}',
      isbn: '${json['isbn']}',
      offset: offset,
      startedAt: at,
      textSha: '${json['text_sha']}',
      before: switch (json) {
        {'before_pages': final int pages, 'before_seconds': final int s} => (
          pages: pages,
          seconds: s,
        ),
        _ => (pages: 0, seconds: 0),
      },
      pausedAt: DateTime.tryParse('${json['paused_at']}'),
    );
  }

  /// The session's id; its ledger id is `session:ebook-<id>`.
  final String id;

  /// The book.
  final String isbn;

  /// Where reading started in the text.
  final int offset;

  /// When the reader opened on it.
  final DateTime startedAt;

  /// The text it was read in.
  final String textSha;

  /// The reads just before it that the PC joins to it: the pace is judged
  /// over the whole.
  final ReadBefore before;

  /// When the app was left with too little read to send; null while reading.
  final DateTime? pausedAt;

  ReadingStart _with({required DateTime startedAt, DateTime? pausedAt}) =>
      ReadingStart(
        id: id,
        isbn: isbn,
        offset: offset,
        startedAt: startedAt,
        textSha: textSha,
        before: before,
        pausedAt: pausedAt,
      );

  /// This start with the app left at [now]: the time away is not reading.
  ReadingStart paused(DateTime now) =>
      _with(startedAt: startedAt, pausedAt: now);

  /// This start gone on with at [now], moved on by the time away; null when
  /// it is over: away for more than [joinGap], or begun over [maxSession]
  /// ago (the app was killed mid-session).
  ReadingStart? resumed(DateTime now) {
    final left = pausedAt;
    final away = left == null ? Duration.zero : now.difference(left);
    final start = startedAt.add(away);
    if (away > joinGap || now.difference(start) > maxSession) return null;
    return left == null ? this : _with(startedAt: start);
  }

  /// The stored form.
  Map<String, Object?> toJson() => {
    'id': id,
    'isbn': isbn,
    'offset': offset,
    'started_at': startedAt.toUtc().toIso8601String(),
    'text_sha': textSha,
    'before_pages': before.pages,
    'before_seconds': before.seconds,
    'paused_at': pausedAt?.toUtc().toIso8601String(),
  };
}

/// A session read in the app and stopped: queued for the PC, which credits
/// it as it stands (no summary is asked for).
class AppSession {
  /// Creates a session.
  const new({
    required this.key,
    required this.startPage,
    required this.endPage,
    required this.pages,
    required this.startedAt,
    required this.endedAt,
  });

  /// The app's id for it.
  final String key;

  /// Where reading started (estimated paper page), the reads joined to it
  /// (see [joinGap]) included.
  final int startPage;

  /// The first page not read (estimated); the book's last page when it was
  /// read to the end.
  final int endPage;

  /// How many pages were read.
  final int pages;

  /// When the reading started (the reader opened).
  final DateTime startedAt;

  /// When it stopped (the reader was left).
  final DateTime endedAt;

  /// It the way the PC will list it.
  SessionInfo get info => SessionInfo(
    id: 'session:ebook-$key',
    startPage: startPage,
    endPage: endPage,
    checkPage: null,
    pages: pages,
    minutes: endedAt.difference(startedAt).inMinutes,
    status: 'credited',
    startedAt: startedAt,
    endedAt: endedAt,
    estimated: true,
  );
}
