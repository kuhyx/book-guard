import 'package:book_guard_app/src/backup_mirror_none.dart'
    if (dart.library.io) 'package:book_guard_app/src/backup_mirror_io.dart'
    as platform;
import 'package:book_guard_app/src/local_store.dart';

/// The store on shared storage (the BookGuard folder on shared storage) that outlives an
/// uninstall, or null where there is none (no permission, no phone). The
/// first call may send the user to the system page that grants "all files
/// access", once per install; later calls return the same answer, unless
/// [again] (the access was just granted).
Future<LocalStore?> openBackupMirror({bool again = false}) =>
    platform.openBackupMirror(again: again);

/// Whether the backup is off for want of "all files access": an uninstall
/// would then lose the login and whatever the PC has not got yet.
Future<bool> backupMissing() => platform.backupMissing();

/// Opens the system page that grants the access.
Future<void> askForBackup() => platform.askForBackup();
