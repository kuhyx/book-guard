import 'package:book_guard_app/src/ebook_store.dart';

/// Under this per page, the PC counts the session as flipped through.
const minSecondsPerPage = 35;

/// What closing the reader does with the running session. Closing never
/// asks: what the PC would refuse is dropped, and only a too-fast session
/// says so, because the reader may not expect it.
enum ReaderExit {
  /// Nothing was running.
  none,

  /// Not a page on: dropped silently.
  underAPage,

  /// Started more than [maxSession] ago: dropped silently.
  tooLong,

  /// Under [minSecondsPerPage] a page, the reads joined to it included:
  /// dropped, with a toast.
  tooFast,

  /// Stopped and queued for the PC.
  stop,
}

/// Judges closing at [offset] and [now] with [start] running.
ReaderExit judgeExit(
  ReadingStart? start,
  int offset,
  EbookMap map,
  DateTime now,
) {
  if (start == null) return ReaderExit.none;
  final pages = map.pageAt(offset) - map.pageAt(start.offset);
  final elapsed = now.difference(start.startedAt);
  if (pages <= 0) return ReaderExit.underAPage;
  if (elapsed > maxSession) return ReaderExit.tooLong;
  final (pages: pagesBefore, seconds: secondsBefore) = start.before;
  if (elapsed.inSeconds + secondsBefore <
      (pages + pagesBefore) * minSecondsPerPage) {
    return ReaderExit.tooFast;
  }
  return ReaderExit.stop;
}
