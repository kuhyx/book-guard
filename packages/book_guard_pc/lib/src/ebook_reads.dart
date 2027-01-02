/// The reads in the app: taken in from its request, and kept for good.
///
/// The app may be killed between the two ends, so the time is that of the
/// clock. What cannot count is refused, and nothing of it is stored.
library;

import 'dart:convert';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/ebook_overlap.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';

/// The kind of the two ends of a read in the app: no photo has it.
const ebookKind = 'ebook';

/// How far the clock of the phone may be ahead.
const _skew = Duration(minutes: 5);

final _name = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// One read, as it was checked when it arrived.
class EbookRead {
  /// Creates it.
  const new({
    required this.key,
    required this.isbn,
    required this.startOffset,
    required this.endOffset,
    required this.startPage,
    required this.endPage,
    required this.startedAt,
    required this.endedAt,
    required this.textSha,
    required this.receivedAt,
    this.lastPage,
  });

  /// Reads a row; names that this version does not know are left out.
  factory fromRow(Object? row) {
    if (row case {
      'session': final String key,
      'isbn': final String isbn,
      'start_offset': final int startOffset,
      'end_offset': final int endOffset,
      'start_page': final int startPage,
      'end_page': final int endPage,
      'started_at': final String startedAt,
      'ended_at': final String endedAt,
      'text_sha': final String textSha,
      'received_at': final String receivedAt,
    }) {
      return EbookRead(
        key: key,
        isbn: isbn,
        startOffset: startOffset,
        endOffset: endOffset,
        startPage: startPage,
        endPage: endPage,
        startedAt: startedAt,
        endedAt: endedAt,
        textSha: textSha,
        receivedAt: receivedAt,
        lastPage: row['last_page'] as int?,
      );
    }
    throw CorruptFileError('a stored read in the app is malformed: $row');
  }

  /// The app's name for it.
  final String key;

  /// The book.
  final String isbn;

  /// Where it began in the text.
  final int startOffset;

  /// Where it ended.
  final int endOffset;

  /// The page of the paper copy at the start.
  final int startPage;

  /// The first page that was not read.
  final int endPage;

  /// The tap on Start.
  final String startedAt;

  /// The tap on Stop.
  final String endedAt;

  /// The hash of the text.
  final String textSha;

  /// When it arrived here.
  final String receivedAt;

  /// The last page of the copy; rows before 2027-01-01 have none.
  final int? lastPage;

  /// From the tap on Start to the tap on Stop.
  Span get span => (start: Moment.parse(startedAt), end: Moment.parse(endedAt));

  /// The session that is listed and credited.
  Session toSession() => Session(
    _end('start', startPage, startedAt),
    _end('end', endPage, endedAt),
    null,
    ebook: EbookSpan(
      key: key,
      isbn: isbn,
      startOffset: startOffset,
      endOffset: endOffset,
      lastPage: lastPage,
    ),
  );

  /// Its row, in the order of the Python twin.
  Map<String, Object?> toRow() => {
    'session': key,
    'isbn': isbn,
    'start_offset': startOffset,
    'end_offset': endOffset,
    'start_page': startPage,
    'end_page': endPage,
    'started_at': startedAt,
    'ended_at': endedAt,
    'text_sha': textSha,
    'received_at': receivedAt,
    'last_page': lastPage,
  };

  PhotoRecord _end(String role, int page, String at) {
    final name = 'ebook-$key-$role';
    return PhotoRecord(
      sha: '${sha256.convert(utf8.encode(name))}',
      name: name,
      takenAt: at,
      uploadedAt: receivedAt,
      kind: ebookKind,
      page: page,
    );
  }
}

/// Why a read cannot count; the sentence is for the log.
class _Refused implements Exception {
  const new(this.why);

  final String why;
}

/// The stored reads.
extension EbookReads on BookHome {
  /// Every read, oldest first; no file is none, a broken one throws.
  List<EbookRead> loadReads() {
    if (!ebookSessions.existsSync()) return [];
    final raw = pythonJsonDecodeBytes(ebookSessions.readAsBytesSync());
    final rows = raw is Map ? raw['sessions'] : null;
    if (rows is! List) {
      throw CorruptFileError('${ebookSessions.path} has no sessions');
    }
    return rows.map(EbookRead.fromRow).toList();
  }

  /// The same as sessions.
  List<Session> appSessions() => [
    for (final read in loadReads()) read.toSession(),
  ];

  /// Answers the request `ebook_session`: stores the read, or says why not.
  Future<Response> recordRead(Map<String, Object?> request) async {
    final EbookRead read;
    try {
      read = _checked(request, Moment.utc(clock()));
    } on _Refused catch (refused) {
      warn('read in the app refused: ${refused.why}');
      return Response.no('refused');
    }
    return await exclusive(dataFolder, () async {
      final stored = loadReads();
      if (stored.any((other) => other.key == read.key)) {
        return Response.ok('already_recorded');
      }
      if (stored.any((other) => overlaps(read.span, other.span))) {
        return Response.no('overlap');
      }
      final paper = paperConflict(read.span, [
        for (final other in stored) other.span.start,
      ]);
      if (paper != null) {
        warn(
          'read in the app refused: pages ${paper.start.page}-'
          '${paper.end.page} were read on paper then',
        );
        return Response.no('paper_overlap');
      }
      writeJson(ebookSessions, {
        'sessions': [
          for (final row in stored.followedBy([read])) row.toRow(),
        ],
      }, indent: 1);
      final session = read.toSession();
      return Response.ok(
        'recorded',
        data: {
          'session_id': session.id,
          'start_page': read.startPage,
          'end_page': session.shownEnd,
          'pages': read.endPage - read.startPage,
        },
      );
    });
  }

  EbookRead _checked(Map<String, Object?> request, Moment now) {
    final key = pythonStrOf(request['session'] ?? '');
    if (!_name.hasMatch(key)) throw const _Refused('no valid name');
    final isbn = pythonStrOf(request['isbn'] ?? '');
    final map = loadMap(isbn)?.map;
    if (map == null) throw _Refused('no page map for ISBN $isbn yet');
    if (request['text_sha'] != map.textSha) {
      throw const _Refused('the text changed since the app took it');
    }
    final (from, to) = (request['start_offset'], request['end_offset']);
    if (from is! int || to is! int || from < 0 || to <= from) {
      throw const _Refused('the offsets are not in order');
    }
    if (to > map.chars) throw const _Refused('the offsets are past the text');
    final started = _tap(request['started_at']);
    final ended = _tap(request['ended_at']);
    if (!(ended > started)) throw const _Refused('the stop is not later');
    if (ended - started > maxSession) throw const _Refused('longer than 6 h');
    if (ended - now > _skew) throw const _Refused('it ends in the future');
    if (now - ended > maxUploadDelay) {
      throw const _Refused('it ended more than 7 days ago');
    }
    final (first, stop) = (map.pageAt(from), map.pageAt(to));
    if (stop <= first) throw const _Refused('less than a page');
    return EbookRead(
      key: key,
      isbn: isbn,
      startOffset: from,
      endOffset: to,
      startPage: first,
      endPage: stop,
      startedAt: '$started',
      endedAt: '$ended',
      textSha: map.textSha,
      receivedAt: '$now',
      lastPage: map.lastPage,
    );
  }

  Moment _tap(Object? raw) =>
      (raw is String ? Moment.tryParseZoned(raw) : null) ??
      (throw _Refused('no time with a zone: $raw'));
}
