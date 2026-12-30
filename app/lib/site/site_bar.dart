/// The strip above the app that only the browser version has: the reading
/// clock, waiting grades, a new book and reset.
library;

import 'dart:async';

import 'package:book_guard_app/site/pace_lock_demo.dart';
import 'package:book_guard_app/site/site_dialogs.dart';
import 'package:book_guard_app/site/site_pc.dart';
import 'package:book_guard_app/site/site_requests.dart';
import 'package:material_ui/material_ui.dart';

/// The strip.
class SiteBar extends StatefulWidget {
  /// Creates it; [onReplaced] rebuilds the app over new records.
  const new({required this.pc, required this.onReplaced, super.key});

  /// The records.
  final SitePc pc;

  /// Called after a new book or a reset.
  final VoidCallback onReplaced;

  @override
  State<SiteBar> createState() => _SiteBarState();
}

class _SiteBarState extends State<SiteBar> {
  Timer? _timer;
  ({int page, DateTime at})? _open;
  List<({String id, String label, String prompt})> _waiting = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_look());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _look());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    final open = await widget.pc.openRead();
    final waiting = await widget.pc.awaiting();
    if (!mounted) return;
    setState(() {
      _open = open;
      _waiting = waiting;
    });
  }

  Future<void> _newBook() async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => NewBookDialog(pc: widget.pc),
    );
    if (added ?? false) widget.onReplaced();
  }

  Future<void> _reset() async {
    final sample = await showDialog<bool>(
      context: context,
      builder: (_) => const ResetDialog(),
    );
    if (sample == null) return;
    await widget.pc.reset(sample: sample);
    widget.onReplaced();
  }

  String _clock(({int page, DateTime at}) open) {
    final read = widget.pc.clock().difference(open.at);
    final seconds = (read.inSeconds % 60).toString().padLeft(2, '0');
    final count = read.inSeconds ~/ secondsPerPage;
    final reach = count < 1 ? '—' : 'p. ${open.page + count - 1}';
    return '▶ p. ${open.page} · ${read.inMinutes}:$seconds · ✓ $reach';
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: Column(
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            for (final w in _waiting)
              OutlinedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      GradeDialog(pc: widget.pc, id: w.id, prompt: w.prompt),
                ),
                child: Text('Grade ${w.label}'),
              ),
            TextButton.icon(
              onPressed: _newBook,
              icon: const Icon(Icons.add),
              label: const Text('Book'),
            ),
            TextButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset'),
            ),
            TextButton.icon(
              onPressed: () => unawaited(showPaceLockDemo(context)),
              icon: const Icon(Icons.lock),
              label: const Text('Demo'),
            ),
          ],
        ),
        if (_open case final open?) Text(_clock(open)),
      ],
    ),
  );
}
