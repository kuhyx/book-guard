/// Makes sessions of the page photos, each time anew from the cache.
///
/// In the order of time a photo is the check photo of a session that waits for
/// one, or the stop of the open start, or a new start. The old check photos
/// are still claimed, so that every session keeps the name it has in the
/// ledger. The rules in full are in `book_guard/_sessions.py`.
library;

import 'dart:convert';

import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:crypto/crypto.dart';

final _checkLabel = RegExp(r'^check\d+_');

/// The sessions that [pages] make, oldest first. [pages] are in the order of
/// time. [breaks] are the times at which a read in the app began: a start
/// before one is closed by it, as the reader went on in the app.
List<Session> buildSessions(
  List<PhotoRecord> pages, [
  List<Moment> breaks = const [],
]) {
  final sessions = <Session>[];
  final pending = <Session>[];
  PhotoRecord? start;
  for (final (at, photo) in pages.indexed) {
    if (_claimsCheck(pending, photo)) continue;
    final after = at + 1 < pages.length ? pages[at + 1] : null;
    final open = start;
    if (open == null ||
        !_closes(open, photo, after) ||
        photo.taken - open.taken > maxSession ||
        breaks.any((at) => open.taken < at && at < photo.taken)) {
      start = photo;
      continue;
    }
    final session = Session(open, photo, checkPageFor(open, photo));
    sessions.add(session);
    pending.add(session);
    start = null;
  }
  return sessions;
}

/// The start that still waits for its stop, if there is one.
PhotoRecord? openStart(
  List<PhotoRecord> pages, [
  List<Moment> breaks = const [],
]) {
  if (pages.isEmpty) return null;
  final used = {
    for (final session in buildSessions(pages, breaks)) ...[
      session.start.sha,
      session.end.sha,
      ?session.check?.sha,
    ],
  };
  final last = pages.last;
  if (used.contains(last.sha) || breaks.any((at) => last.taken < at)) {
    return null;
  }
  return last;
}

/// The page that an old session had to prove, drawn by the hashes of its two
/// photos. Null if the stop is before the start.
int? checkPageFor(PhotoRecord start, PhotoRecord end) {
  final (low, high) = (start.page ?? 0, end.page ?? 0);
  if (high < low) return null;
  final seed = sha256.convert(utf8.encode(start.sha + end.sha)).bytes;
  final drawn = seed
      .take(8)
      .fold(BigInt.zero, (sum, byte) => (sum << 8) + BigInt.from(byte));
  return low + (drawn % BigInt.from(high - low + 1)).toInt();
}

// A later page can always be the stop. The same page can after a while of
// reading, but not if a later page follows soon: then it is the start taken
// again, and that page is the stop.
bool _closes(PhotoRecord start, PhotoRecord photo, PhotoRecord? after) {
  final (low, high) = (start.page ?? 0, photo.page ?? 0);
  if (high != low) return high > low;
  if (photo.taken - start.taken < retakeTime) return false;
  return after == null ||
      (after.page ?? 0) <= high ||
      after.taken - photo.taken > maxSession;
}

// From the day of the drop only a photo that an old app named so is a check.
bool _claimsCheck(List<Session> pending, PhotoRecord photo) {
  if (!photo.taken.localDay.isBefore(checkDrop) &&
      !_checkLabel.hasMatch(photo.name)) {
    return false;
  }
  for (final session in pending) {
    if (session.checkPage == photo.page && photo.taken > session.end.taken) {
      session.check = photo;
      pending.remove(session);
      return true;
    }
  }
  return false;
}
