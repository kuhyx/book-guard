import 'package:book_guard_app/src/local_store.dart';

/// The web build keeps nothing, so it has nothing to back up.
Future<LocalStore?> openBackupMirror({bool again = false}) async => null;

/// Nothing to back up, so nothing is missing.
Future<bool> backupMissing() async => false;

/// Nothing to ask for.
Future<void> askForBackup() async {}
