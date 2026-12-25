import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/iso_offset.dart';
import 'package:book_guard_app/src/journal.dart';

/// How long after it was taken the PC still takes a photo
/// (`MAX_UPLOAD_DELAY` in `book_guard/_constants.py`).
const maxUploadDelay = Duration(days: 7);

bool _session(JournalEntry e) => e.label == 'start' || e.label == 'stop';

/// The session photos in [journal] that [state] shows refused although the
/// phone knows their page, oldest first: the refusal is about the file, not
/// the reading, so the session is still on.
///
/// 2026-12-25: a camera app wrote a time the PC could not read. The PC
/// refused the start photo, the phone took that for the last word, and the
/// photo of the last page was offered as a new start: 25 pages gone.
///
/// Left out: a photo too late to count, and one taken again (the next
/// session photo has the same label).
List<JournalEntry> refusedPhotos(
  GuardState? state,
  List<JournalEntry> journal,
) {
  final byName = {
    for (final p in state?.photos ?? const <PhotoInfo>[]) p.name: p,
  };
  final photos = [...journal.where(_session)];
  return [
    for (final (i, e) in photos.indexed)
      if (byName[e.name] case final pc?
          when !pc.accepted &&
              !pc.late &&
              e.page != null &&
              (i + 1 == photos.length || photos[i + 1].label != e.label))
        e,
  ];
}

/// The names of [refusedPhotos] no accepted session photo came after: they
/// still decide what the reader does next.
Set<String> refusedOpen(GuardState? state, List<JournalEntry> journal) {
  final refused = {for (final e in refusedPhotos(state, journal)) e.name};
  if (refused.isEmpty) return refused;
  final accepted = {
    for (final p in state?.photos ?? const <PhotoInfo>[])
      if (p.accepted) p.name,
  };
  final last = journal.lastIndexWhere(
    (e) => _session(e) && accepted.contains(e.name),
  );
  return {
    for (final e in journal.skip(last + 1))
      if (refused.contains(e.name)) e.name,
  };
}

/// Sends a refused photo's number and time again.
extension RefusedPhotos on GuardApi {
  /// Queues the page and the time of every one of [refusedPhotos], once per
  /// photo: the PC has the file, so with both known it counts after all.
  Future<void> resendRefused(GuardState? state, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    final owed = [
      for (final e in refusedPhotos(state, await journal.load()))
        if (!e.resent && at.difference(e.takenAt) < maxUploadDelay) e,
    ];
    if (owed.isEmpty) return;
    for (final e in owed) {
      await sendQueued('type_page', {
        'photo': e.name,
        'page': e.page,
        'taken_at': isoWithOffset(e.takenAt),
      }, wait: false);
      await errors.event('photo', 'resent-refused', {'photo': e.name});
    }
    // After the queueing: killed in between, it is sent twice, never lost.
    await journal.markResent({for (final e in owed) e.name});
  }
}
