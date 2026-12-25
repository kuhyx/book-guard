import 'dart:io';

import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/local_store_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Where the backup lives; survives an uninstall because it is outside
/// `/sdcard/Android/data`.
/// A slot (test) build sets `SYNC_NAMESPACE` so it never shares the folder
/// with the real app.
const _namespace = String.fromEnvironment('SYNC_NAMESPACE');
const kBackupDir = _namespace == ''
    ? '/sdcard/BookGuard'
    : '/sdcard/BookGuard-$_namespace';

Future<LocalStore?>? _opened;

/// The backup store, opened once per run (see `openBackupMirror`).
Future<LocalStore?> openBackupMirror({bool again = false}) {
  if (again) _opened = null;
  return _opened ??= _open();
}

// coverage:ignore-start
/// Whether the backup is off for want of "all files access".
Future<bool> backupMissing() async =>
    Platform.isAndroid && !await Permission.manageExternalStorage.isGranted;

/// Opens the system page that grants it; back once that page is left.
Future<void> askForBackup() async {
  await Permission.manageExternalStorage.request();
}
// coverage:ignore-end

Future<LocalStore?> _open() async {
  if (!Platform.isAndroid) return null;
  try {
    if (!await _granted()) return null;
    return await mirrorIn(Directory(kBackupDir));
  } on Exception catch (error) {
    debugPrint('book-guard: no backup folder ($error)');
    return null;
  }
}

// coverage:ignore-start
/// Whether "all files access" is held. When it is not, asks once per
/// install (a marker in the app's own folder remembers): the system page
/// opens, kuhy flips one switch, and the restore runs right away. Never on
/// every launch: from then on `BackupCue` stands in the bar until it is
/// granted.
Future<bool> _granted() async {
  if (await Permission.manageExternalStorage.isGranted) return true;
  final base = await getApplicationSupportDirectory();
  final asked = File('${base.path}/backup_asked');
  if (asked.existsSync()) return false;
  await asked.create(recursive: true);
  return (await Permission.manageExternalStorage.request()).isGranted;
}
// coverage:ignore-end

/// The backup store in [dir], created if need be; null when it cannot be
/// written to.
Future<LocalStore?> mirrorIn(Directory dir) async {
  try {
    await dir.create(recursive: true);
    final probe = File('${dir.path}/.write_test');
    await probe.writeAsString('ok');
    await probe.delete();
    return FileStore(dir);
  } on FileSystemException catch (error) {
    debugPrint('book-guard: backup folder ${dir.path} not writable ($error)');
    return null;
  }
}
