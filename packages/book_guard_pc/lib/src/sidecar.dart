/// The phone's note on a photo: `<photo>.json`, sent before the photo.
///
/// `page` is the number that the reader saw and confirmed: it is the page, and
/// the PC reads none itself. `ocr_page` is what the phone alone had read.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// A note; each part is null if the phone did not give it.
typedef Sidecar = ({int? page, int? ocrPage, Moment? takenAt});

const Sidecar _none = (page: null, ocrPage: null, takenAt: null);

/// Where the note on [photo] is.
File sidecarOf(File photo) => File('${photo.path}.json');

/// A time of the phone with its zone; null for anything else, as a time with
/// no zone can mean two instants.
Moment? zonedTime(Object? raw) =>
    raw is String ? Moment.tryParseZoned(raw) : null;

/// Whether [raw] is a box `[left, top, right, bottom]` with an inside.
bool isBox(Object? raw) => switch (raw) {
  [final int left, final int top, final int right, final int bottom] =>
    right > left && bottom > top,
  _ => false,
};

/// Reads notes.
extension Sidecars on BookHome {
  /// The note on [photo]; an empty one if there is none to read.
  Sidecar readSidecar(File photo) {
    final note = sidecarOf(photo);
    if (!note.existsSync()) return _none;
    try {
      final raw = pythonJsonDecodeBytes(note.readAsBytesSync());
      if (raw is! Map<String, Object?>) return _none;
      final (page, ocrPage) = (raw['page'], raw['ocr_page']);
      return (
        page: page is int ? page : null,
        ocrPage: ocrPage is int ? ocrPage : null,
        takenAt: zonedTime(raw['taken_at']),
      );
    } on Exception catch (error) {
      warn('ignoring the unreadable note ${note.path} ($error)');
      return _none;
    }
  }
}
