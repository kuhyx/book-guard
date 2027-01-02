/// Puts the snapshot on the share, for the app and for a person.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/library.dart';
import 'package:book_guard_pc/src/render.dart';
import 'package:book_guard_pc/src/session_files.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/thumbs.dart';

/// Writes it.
extension Publish on BookHome {
  /// Writes `NEXT.txt`, `state.json`, the library and the files of the
  /// sessions. A failure is only logged: the ledger is the record.
  Future<void> publish(Snapshot snap) async {
    await fillThumbs();
    writeSessionFiles(snap);
    writeLibrary(snap);
    final lines = [
      'book-guard -- open this after uploading photos.',
      '',
      ...snap.statusLines(),
      '',
      'How: photo of the open page when you START, photo when you STOP,',
      'then the summary. Upload the photos to Reading/inbox with the',
      'dufs app. Page numbers must be visible.',
    ];
    try {
      writeText(next, '${lines.join('\n')}\n');
      writeJson(state, stateJson(snap), indent: 1);
    } on FileSystemException catch (error) {
      warn('could not write ${next.path}: $error');
    }
  }
}
