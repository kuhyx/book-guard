/// The demo of the reading lock: the real rule over invented numbers.
///
/// Nothing is read from or written to the visitor's records.
library;

import 'dart:async';

import 'package:book_guard_app/site/lock_demo_shell.dart';
import 'package:book_guard_app/site/site_state.dart';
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
            open ? 'The PC would open' : '$_behind pages behind',
            style: text.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const Text(
            'The real tool locks the PC while you are behind your monthly '
            'pace and have read under $dailyPassPages pages today. This is '
            'a demo with invented numbers: nothing is locked.',
            textAlign: TextAlign.center,
          ),
          LinearProgressIndicator(value: _read / dailyPassPages),
          Text('$_read of $dailyPassPages pages passed today'),
          FilledButton(
            onPressed: open ? null : _readMore,
            child: const Text('Pretend $_session pages passed'),
          ),
        ],
      ),
    );
  }
}
