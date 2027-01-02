/// What a photo was taken for: the app names each after its button, `start_`,
/// `stop_` or `check<page>_`.
///
/// A page number that the PC reads is never taken, so this is only for the
/// labelled photos that check a page reader.
library;

import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_overlap.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/session_pairing.dart';

final _label = RegExp(r'^(start|stop|check(\d+))_');

/// The pages that the number of the photo [name], taken at [taken], must fit,
/// by the names of `manifest.json`. [app] are the sessions read in the app.
Map<String, Object?> contextOf(
  String name,
  Moment taken,
  Map<String, PhotoRecord> photos,
  Ledger ledger, [
  List<Session> app = const [],
]) {
  final book = ledger.bookAt(taken);
  final label = _label.firstMatch(name);
  final closing = sessionBreaks([
    for (final read in app) read.start.taken,
  ], ledger);
  (String, int?)? clue() {
    if (label == null) return null;
    if (label[2] case final asked?) return ('expected', int.parse(asked));
    final pages = pagesOf(ledger, photos);
    if (label[1] == 'stop') return ('after', openStart(pages, closing)?.page);
    // The end of the last session, not the last photo: a check photo is taken
    // after the stop.
    final ends = [
      for (final session in buildSessions(pages, closing))
        if (!(session.end.taken > taken) &&
            ledger.bookAt(session.end.taken)?.isbn == book?.isbn)
          session.end,
      for (final read in app)
        if (read.ebook?.isbn == book?.isbn && !(read.end.taken > taken))
          read.end,
    ];
    PhotoRecord? last;
    for (final end in ends) {
      if (last == null || end.taken > last.taken) last = end;
    }
    return ('near', last?.page);
  }

  return {
    if (clue() case (final name, final page?)) name: page,
    'last_page': ?book?.pages,
  };
}
