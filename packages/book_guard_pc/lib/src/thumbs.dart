/// Small copies of the filed photos, for the gallery of the app: a photo is 2
/// or 3 MB, and the gallery shows dozens.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/photo_file.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:image/image.dart' as img;

const _edge = 400;

/// Makes them.
extension Thumbs on BookHome {
  /// Writes the small copy of [filed], unless it is there. A failure is only
  /// logged.
  ///
  /// [rotation] is the turn that makes the text upright, in degrees
  /// counter-clockwise. [opened] is the photo, if the caller has it open.
  Future<void> makeThumb(
    File filed, {
    int rotation = 0,
    PhotoFile? opened,
  }) async {
    final target = File('$thumbs/${thumbName(filed.uri.pathSegments.last)}');
    if (target.existsSync()) return;
    final photo = opened ?? await openPhoto(filed, warn: warn);
    if (photo == null) return;
    // The package turns clockwise.
    final image = rotation == 0
        ? photo.upright
        : img.copyRotate(photo.upright, angle: 360 - rotation);
    try {
      target.parent.createSync(recursive: true);
      target.writeAsBytesSync(smallJpg(image, _edge, 80));
    } on FileSystemException catch (error) {
      warn('no small copy of ${filed.path} ($error)');
    }
  }

  /// Makes those that are missing.
  Future<void> fillThumbs() async {
    final folder = Directory(processed);
    if (!folder.existsSync()) return;
    final files = folder.listSync().whereType<File>().toList()
      ..sort((one, other) => one.path.compareTo(other.path));
    for (final file in files) {
      await makeThumb(file);
    }
  }
}
