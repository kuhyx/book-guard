import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:book_guard_app/src/ebook_map.dart';
import 'package:book_guard_app/src/ebook_models.dart';
import 'package:book_guard_app/src/ebook_picture.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:crypto/crypto.dart';

export 'package:book_guard_app/src/ebook_map.dart';
export 'package:book_guard_app/src/ebook_models.dart';
export 'package:book_guard_app/src/ebook_picture.dart';

/// The in-app reader's device side: the downloaded text and map, where the
/// reader is, and a running session.
///
/// Everything lives in the app's own store (its support folder on the
/// phone), so reading works with the PC and the network both gone; the
/// finished session goes to the PC through the outbox as an
/// `ebook_session` request (`book_guard/_ebook_sessions.py`).
extension EbookStore on GuardApi {
  static const _dir = 'ebook/';
  static const _pending = 'pending/';

  Uint8List _bytes(Object? json) =>
      Uint8List.fromList(utf8.encode(jsonEncode(json)));

  Future<Object?> _json(String name) async {
    final raw = await store.read(name);
    if (raw == null) return null;
    try {
      return jsonDecode(utf8.decode(raw));
    } on FormatException {
      return null;
    }
  }

  /// The ebook kept on the device for [isbn], or null.
  Future<Ebook?> cachedEbook(String isbn) async {
    final map = EbookMap.fromJson(await _json('$_dir$isbn.map.json'));
    final text = await store.read('$_dir$isbn.txt');
    if (map == null || text == null) return null;
    return await _withPictures(map, utf8.decode(text));
  }

  Future<Ebook> _withPictures(EbookMap map, String text) async => Ebook(
    map,
    text,
    pictures: BookPicture.listOf(
      await _json('$_dir${map.isbn}.images.json'),
      map.textSha,
    ),
  );

  /// Where [picture] of [isbn] is kept on the device.
  static String _pictureName(String isbn, BookPicture picture) =>
      '$_dir$isbn/${picture.file.split('/').last}';

  /// [picture] of [isbn]: the kept copy, else the PC's, which is then kept.
  Future<Uint8List?> loadPicture(String isbn, BookPicture picture) async {
    final name = _pictureName(isbn, picture);
    final kept = await store.read(name);
    if (kept != null) return kept;
    try {
      final bytes = await fetchBytes(picture.file);
      if (bytes != null) await store.write(name, bytes);
      return bytes;
    } on Exception {
      return null; // offline: the reader shows an empty frame
    }
  }

  /// Keeps every picture of [ebook] on the device, for reading offline.
  /// Stops at the first one the PC does not give: the next refresh goes on.
  Future<void> keepPictures(Ebook ebook) async {
    final isbn = ebook.map.isbn;
    final kept = {...await store.list('$_dir$isbn/')};
    for (final picture in ebook.pictures) {
      if (kept.contains(_pictureName(isbn, picture))) continue;
      if (await loadPicture(isbn, picture) == null) return;
    }
  }

  /// Fetches [ref]'s list of pictures. Without it the kept one stands: the
  /// text can be read either way.
  Future<void> _syncList(String isbn, EbookRef ref) async {
    if (ref.images.isEmpty) return;
    try {
      final list = await fetchBytes(ref.images);
      if (list != null) await store.write('$_dir$isbn.images.json', list);
    } on Exception {
      return;
    }
  }

  /// Fetches [ref]'s map and list of pictures, and its text unless the kept
  /// one is the same; keeps them. Offline, or on anything wrong, the kept
  /// copy (or null).
  Future<Ebook?> syncEbook(String isbn, EbookRef ref) async {
    final kept = await cachedEbook(isbn);
    try {
      final raw = await fetchBytes(ref.map);
      final map = raw == null ? null : EbookMap.fromJson(_decode(raw));
      if (map == null) return kept;
      var text = kept?.text;
      if (kept == null || kept.map.textSha != map.textSha) {
        final bytes = await fetchBytes(map.textPath);
        if (bytes == null || sha256.convert(bytes).toString() != map.textSha) {
          return kept;
        }
        text = utf8.decode(bytes);
        await store.write('$_dir$isbn.txt', bytes);
      }
      await store.write('$_dir$isbn.map.json', raw!);
      await _syncList(isbn, ref);
      return await _withPictures(map, text!);
    } on Exception {
      return kept;
    }
  }

  Object? _decode(Uint8List raw) {
    try {
      return jsonDecode(utf8.decode(raw));
    } on FormatException {
      return null;
    }
  }

  /// Where the reader was in [isbn], or null.
  Future<int?> readingPosition(String isbn) async {
    final raw = await _json('$_dir$isbn.pos');
    return raw is int ? raw : null;
  }

  /// Remembers where the reader is in [isbn].
  Future<void> savePosition(String isbn, int offset) =>
      store.write('$_dir$isbn.pos', _bytes(offset));

  /// The reading font size chosen in the settings; null until one was
  /// (the reader then picks one for the window).
  Future<double?> savedFontSize() async {
    final raw = await _json('${_dir}font');
    return raw is num ? raw.toDouble() : null;
  }

  /// Remembers the reading font size.
  Future<void> saveFontSize(double size) =>
      store.write('${_dir}font', _bytes(size));

  /// The running in-app session in [isbn], if one was started.
  Future<ReadingStart?> readingStart(String isbn) async =>
      ReadingStart.fromJson(await _json('$_dir$isbn.start.json'));

  /// Keeps [start] at once: the tap is the session's clock.
  Future<void> startReading(ReadingStart start) =>
      store.write('$_dir${start.isbn}.start.json', _bytes(start.toJson()));

  /// Forgets the running session in [isbn] (nothing is sent).
  Future<void> cancelReading(String isbn) =>
      store.delete('$_dir$isbn.start.json');

  /// What the reads just before one starting at [offset] and [now] add up
  /// to, when the PC will join them: the book closed for [joinGap] at most
  /// and opened again on the same page.
  Future<ReadBefore> readBefore(EbookMap map, int offset, DateTime now) async {
    if (await _json('$_dir${map.isbn}.last.json') case {
      'offset': final int end,
      'ended_at': final String at,
      'pages': final int pages,
      'seconds': final int seconds,
    }) {
      final gap = now.difference(DateTime.parse(at));
      if (!gap.isNegative &&
          gap <= joinGap &&
          map.pageAt(end) == map.pageAt(offset)) {
        return (pages: pages, seconds: seconds);
      }
    }
    return (pages: 0, seconds: 0);
  }

  /// Whether a read already sent went on to the end of the story in [map].
  Future<bool> readToEnd(EbookMap map) async =>
      switch (await _json('$_dir${map.isbn}.last.json')) {
        {'offset': final int end} => end >= map.end,
        _ => false,
      };

  /// Stops [start] at [endOffset] and [now]: queues the session for the PC,
  /// which credits it. The PC computes the credited pages with its own map;
  /// [map] only names them here.
  Future<AppSession> stopReading(
    ReadingStart start,
    int endOffset,
    EbookMap map,
    DateTime now,
  ) async {
    final requestId = newId();
    final first = map.pageAt(start.offset) - start.before.pages;
    final done = AppSession(
      key: start.id,
      startPage: first,
      endPage: map.shownPage(endOffset),
      pages: map.pageAt(endOffset) - first,
      startedAt: start.startedAt,
      endedAt: now,
    );
    final request = {
      'id': requestId,
      'type': 'ebook_session',
      'session': start.id,
      'isbn': start.isbn,
      'start_offset': start.offset,
      'end_offset': endOffset,
      'started_at': start.startedAt.toUtc().toIso8601String(),
      'ended_at': now.toUtc().toIso8601String(),
      'text_sha': start.textSha,
    };
    await outbox.put('requests/$requestId.json', _bytes(request));
    await store.write(
      '$_pending$requestId',
      Uint8List.fromList(utf8.encode('In-app reading ${done.info.span}')),
    );
    await store.write(
      '$_dir${start.isbn}.last.json',
      _bytes({
        'offset': endOffset,
        'ended_at': now.toUtc().toIso8601String(),
        'pages': done.pages,
        'seconds':
            now.difference(start.startedAt).inSeconds + start.before.seconds,
      }),
    );
    await cancelReading(start.isbn);
    // Not waited for: with the PC off it would hold up closing the book.
    unawaited(flush());
    return done;
  }
}
