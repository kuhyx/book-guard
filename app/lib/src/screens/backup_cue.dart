import 'dart:async';

import 'package:book_guard_app/src/backup_mirror.dart' as backup;
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// The bar's button while the backup folder is out of reach, gone once it
/// is not.
///
/// The app asked for "all files access" once per install, then ran without
/// a backup and never said so (found 2026-12-25): with it off, an uninstall
/// loses the login and every photo the PC has not got yet.
class BackupCue extends StatefulWidget {
  /// Creates the cue; [missing] and [ask] are replaced in tests.
  const new({
    required this.onGranted,
    super.key,
    this.missing = backup.backupMissing,
    this.ask = backup.askForBackup,
  });

  /// Called once, when the access is there after having been missing: the
  /// app starts over on the backed-up store, so the restore runs at once.
  final VoidCallback onGranted;

  /// Whether the access is missing.
  final Future<bool> Function() missing;

  /// Opens the system page that grants it.
  final Future<void> Function() ask;

  @override
  State<BackupCue> createState() => _BackupCueState();
}

class _BackupCueState extends State<BackupCue> with WidgetsBindingObserver {
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  /// The switch may also be flipped in the system settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _check() async {
    final missing = await widget.missing();
    // The resume and the answer to the tap both check: only one may report.
    if (!mounted || missing == _missing) return;
    setState(() => _missing = missing);
    if (!missing) widget.onGranted();
  }

  Future<void> _ask() async {
    await widget.ask();
    await _check();
  }

  @override
  Widget build(BuildContext context) => _missing
      ? IconButton(
          tooltip: 'Backup',
          icon: Icon(
            Icons.sd_card_alert,
            semanticLabel: 'backup is off, allow file access',
            color: context.statusColors.warning,
          ),
          onPressed: _ask,
        )
      : const SizedBox.shrink();
}
