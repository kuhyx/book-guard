/// The demo of the reading lock: the real rule over invented numbers.
///
/// Nothing is read from or written to the visitor's records.
library;

import 'dart:async';

import 'package:book_guard_app/site/lock_demo_shell.dart';
import 'package:book_guard_app/site/site_state.dart';
import 'package:book_guard_app/src/screens/icon_num.dart';
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// Pages behind the pace line in the demo.
const _behind = 34;

/// Pages one tap of the demo "reads".
const _session = 5;

/// Opens the demo.
Future<void> showPaceLockDemo(BuildContext context) =>
    showLockDemo(context, builder: (_, unlock) => _PaceLock(onUnlock: unlock));

class _PaceLock extends StatefulWidget {
  const new({required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  State<_PaceLock> createState() => _PaceLockState();
}

class _PaceLockState extends State<_PaceLock> {
  int _read = 0;

  void _readMore() {
    setState(() => _read += _session);
    if (_read >= dailyPassPages) widget.onUnlock();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final open = _read >= dailyPassPages;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        spacing: 16,
        children: [
          Text(
            open ? 'Open' : '$_behind behind',
            style: text.headlineSmall,
            textAlign: TextAlign.center,
          ),
          // Nothing here is locked: invented numbers.
          const AppPill('Demo', icon: Icons.science),
          LinearProgressIndicator(value: _read / dailyPassPages),
          IconNum(Icons.today, '$_read / $dailyPassPages'),
          FilledButton.icon(
            onPressed: open ? null : _readMore,
            icon: const Icon(Icons.menu_book),
            label: const Text('Pretend +$_session'),
          ),
        ],
      ),
    );
  }
}
