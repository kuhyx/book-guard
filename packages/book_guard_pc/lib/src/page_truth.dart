/// A photo whose number the phone read wrong, kept to check a reader with.
///
/// The phone says what it read and what the reader made of it. If the two
/// differ, the photo goes into the folder of labelled photos, outside of the
/// repo, with a row in its `manifest.json`.
///
/// The caller holds the write lock. Nothing here ever stops the pass.
library;

import 'dart:io';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:python_compat/python_compat.dart';

/// Keeps them.
extension PageTruth on BookHome {
  /// Keeps [photo] if [read], the number of the phone, is not [page], that of
  /// the reader.
  void keepMisread(
    File photo,
    String sha,
    Map<String, Object?> context, {
    required int? read,
    required int? page,
  }) {
    if (read == null || page == null || read == page) return;
    final name = photo.uri.pathSegments.last;
    logError('photo', 'ocr corrected', {
      'photo': name,
      'ocr_page': read,
      'page': page,
    });
    final file = '${cutHash(sha)}-$name';
    try {
      _addRow(photo, file, {
        'file': file,
        'context': context,
        'page': page,
        'ocr_page': read,
        'why':
            "${isoDay(Moment.local(clock()).localDay)}: the phone's OCR "
            'offered $read, the reader corrected it to $page',
      });
    } on Exception catch (error) {
      warn('no page_truth row for $name ($error)');
      logError('photo', 'page_truth row not written', {
        'photo': name,
        'detail': '$error',
      });
    }
  }

  void _addRow(File photo, String file, Map<String, Object?> row) {
    final manifest = File('$pageTruth/manifest.json');
    final rows = manifest.existsSync()
        ? pythonJsonDecodeBytes(manifest.readAsBytesSync())
        : const <Object?>[];
    if (rows is! List) {
      throw FormatException('${manifest.path} is not a list of rows');
    }
    if (rows.any((known) => known is Map && known['file'] == file)) return;
    manifest.parent.createSync(recursive: true);
    photo.copySync('$pageTruth/$file');
    writeJson(manifest, [...rows, row], indent: 2);
  }
}
