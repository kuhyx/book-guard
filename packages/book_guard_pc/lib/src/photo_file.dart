/// A photo, and when the camera took it: that time is the clock of a session.
///
/// It is what tells "I read from 21:04 to 21:38" from "I sent two photos at
/// 21:40".
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:book_guard_pc/src/gray_page.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:crypto/crypto.dart';
import 'package:gatelock/gatelock.dart';
import 'package:image/image.dart' as img;

const _takenTag = 0x9003;
const _takenZone = 0x9011;
const _savedTag = 0x0132;
const _savedZone = 0x9010;

final _stamp = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})$');
final _zone = RegExp(r'^([+-])(\d+):(\d+)$');
final _padding = RegExp(r'^[\x00 \t\r\n]+|[\x00 \t\r\n]+$');

/// A photo that could be read.
class PhotoFile {
  /// Creates it.
  const new({required this.sha, required this.takenAt, required this.upright});

  /// The hash of its bytes: its name in the cache.
  final String sha;

  /// When it was taken, if it says so.
  final Moment? takenAt;

  /// Its picture, turned as the camera said. Not by the text on it: a phone
  /// that points straight down cannot tell which way is up.
  final img.Image upright;

  /// A smaller copy for a model; 1600 pixels still show 9 point print.
  Uint8List get forModel => smallJpg(upright, 1600, 85);
}

/// [image] as a JPEG that fits into [edge].
Uint8List smallJpg(img.Image image, int edge, int quality) {
  final (width, height) = fitInto(edge, image.width, image.height);
  final small = width == image.width && height == image.height
      ? image
      : img.copyResize(
          image,
          width: width,
          height: height,
          interpolation: img.Interpolation.average,
        );
  return img.encodeJpg(small, quality: quality);
}

/// Reads [file]; null if it is no whole picture, or not yet. The caller leaves
/// it where it is, and tries again later.
Future<PhotoFile?> openPhoto(File file, {GateLog warn = warnOnStderr}) {
  PhotoFile? bad(Object why, _) {
    warn('${file.path} is not (yet) a readable image: $why');
    return null;
  }

  return Future<PhotoFile?>.sync(() {
    final bytes = file.readAsBytesSync();
    if (!isWhole(bytes)) throw const FormatException('it is cut short');
    final image = img.decodeImage(bytes);
    if (image == null) throw const FormatException('of no known kind');
    return PhotoFile(
      sha: '${sha256.convert(bytes)}',
      takenAt: captureTime(image.exif),
      upright: img.bakeOrientation(image),
    );
    // A broken file must not stop the pass, whatever the decoder throws.
  }).onError<Object>(bad);
}

/// Whether the picture in [bytes] has its end. The decoder fills up half a
/// photo with gray, so it does not tell.
bool isWhole(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  bool starts(List<int> sign, [int at = 0]) =>
      bytes.length >= at + sign.length &&
      [for (final (i, byte) in sign.indexed) bytes[at + i] == byte].every(_yes);
  if (starts(const [0x89, 0x50, 0x4e, 0x47])) {
    final end = bytes.length - 8;
    return end > 0 && starts(const [0x49, 0x45, 0x4e, 0x44], end);
  }
  if (starts(const [0x52, 0x49, 0x46, 0x46])) {
    return bytes.length > 12 &&
        bytes.length >= data.getUint32(4, Endian.little) + 8;
  }
  if (!starts(const [0xff, 0xd8])) return false;
  // Over the segments, as one of them can hold a small picture of its own.
  var at = 2;
  while (at + 4 <= bytes.length && bytes[at] == 0xff && bytes[at + 1] != 0xda) {
    at += 2 + data.getUint16(at + 2);
  }
  for (; at + 1 < bytes.length; at++) {
    if (bytes[at] == 0xff && bytes[at + 1] == 0xd9) return true;
  }
  return false;
}

bool _yes(bool value) => value;

/// The time in [exif]; null if there is none, or none that exists.
///
/// The camera that the app opens writes no original time, only the plain one,
/// at the moment of the photo. With no zone it is the time of this PC: a photo
/// with a doubt about its zone is better proof than none.
Moment? captureTime(img.ExifData exif) {
  final inner = exif.exifIfd;
  final taken = _text(inner[_takenTag]);
  return taken.isNotEmpty
      ? exifMoment(taken, _text(inner[_takenZone]))
      : exifMoment(_text(exif.imageIfd[_savedTag]), _text(inner[_savedZone]));
}

// Ends of a text are NUL. A camera once wrote two, and the session was lost.
String _text(img.IfdValue? value) => '${value ?? ''}'.replaceAll(_padding, '');

/// The moment of an EXIF time [text] with its [zone], such as `+02:00`.
Moment? exifMoment(String text, String zone) {
  final found = _stamp.firstMatch(text);
  if (found == null) return null;
  final [year, month, day, hour, minute, second] = [
    for (var group = 1; group <= 6; group++) int.parse(found[group]!),
  ];
  final clock = DateTime.utc(year, month, day, hour, minute, second);
  final real =
      year > 0 &&
      clock.month == month &&
      clock.day == day &&
      hour < 24 &&
      minute < 60 &&
      second < 60;
  if (!real) return null;
  final offset = _offsetOf(zone);
  return offset == null
      ? Moment.local(DateTime(year, month, day, hour, minute, second))
      : Moment(clock.subtract(offset), offset);
}

Duration? _offsetOf(String zone) {
  final found = _zone.firstMatch(zone);
  if (found == null) return null;
  final size = Duration(
    hours: int.parse(found[2]!),
    minutes: int.parse(found[3]!),
  );
  if (size >= const Duration(days: 1)) return null;
  return found[1] == '-' ? -size : size;
}
