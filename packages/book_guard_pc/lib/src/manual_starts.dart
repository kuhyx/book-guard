/// Starts that were typed on the command line, as the photo could not be taken.
///
/// Each is a signed `start:` row and stands for a photo without text. A real
/// photo of the same page that comes next takes its place.
library;

import 'dart:convert';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:crypto/crypto.dart';

/// The kind of a start by hand in the ledger.
const startKind = 'start';

/// The photo that [entry] stands for.
PhotoRecord recordOf(Entry entry) {
  final at = entry.detail['at']!;
  return PhotoRecord(
    sha: '${sha256.convert(utf8.encode(entry.id))}',
    name: PhotoWord.manualStart,
    takenAt: at,
    uploadedAt: at,
    kind: PhotoWord.page,
    page: int.parse(entry.detail['page']!),
  );
}

/// The page photos and the starts by hand that no photo took the place of, in
/// the order of time: what every caller makes sessions of.
List<PhotoRecord> pagesOf(Ledger ledger, Map<String, PhotoRecord> photos) {
  final real = usablePages(photos);
  return [
    ...real,
    for (final entry in ledger.ofKind(startKind))
      if (recordOf(entry) case final start when _next(start, real) == null)
        start,
  ]..sort(byTaken);
}

/// The start by hand whose place the photo [sha] took, if any.
Entry? replacedBy(Ledger ledger, Map<String, PhotoRecord> photos, String sha) {
  final real = usablePages(photos);
  for (final entry in ledger.ofKind(startKind)) {
    if (_next(recordOf(entry), real)?.sha == sha) return entry;
  }
  return null;
}

PhotoRecord? _next(PhotoRecord start, List<PhotoRecord> real) {
  for (final photo in real) {
    if (!(photo.taken > start.taken)) continue;
    final same =
        photo.page == start.page && photo.taken - start.taken <= maxSession;
    return same ? photo : null;
  }
  return null;
}

/// Writes down that a photo took the place of a start by hand.
extension LogReplacement on BookHome {
  /// Does so for [photo]; each photo is read once, so it is logged once.
  void logReplacement(
    Ledger ledger,
    Map<String, PhotoRecord> photos,
    PhotoRecord photo,
  ) {
    final entry = replacedBy(ledger, photos, photo.sha);
    if (entry == null) return;
    logError('start', 'manual start replaced', {
      'start': entry.id,
      'photo': photo.sha,
      'at': entry.detail['at'],
    });
  }
}
