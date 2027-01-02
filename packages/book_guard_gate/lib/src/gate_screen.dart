/// The lock on one monitor.
library;

import 'dart:async';

import 'package:book_guard_gate/src/answer_column.dart';
import 'package:book_guard_gate/src/bits.dart';
import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_gate/src/reading_column.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:design_system/design_system.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// Two columns from this width on.
const double kTwoColumns = 1100;

/// All that one monitor shows.
class GateScreen extends StatelessWidget {
  /// Draws [state] on the monitor [at].
  const new({
    required this.state,
    required this.window,
    required this.at,
    required this.isDemo,
    required this.onEnd,
    super.key,
  });

  /// What all monitors share.
  final GateState state;

  /// The lock.
  final GateWindow window;

  /// The monitor.
  final GateSurface at;

  /// Whether it can be closed.
  final bool isDemo;

  /// Ends the evening; null outside of it.
  final VoidCallback? onEnd;

  Widget _columns(double width) {
    final theme = at.theme;
    final columns = [
      for (final column in [
        ReadingColumn(state, theme),
        AnswerColumn(state, theme, isFirst: at.first),
      ])
        SizedBox(width: kColumn * theme.density, child: column),
    ];
    return width < kTwoColumns
        ? Column(
            mainAxisSize: MainAxisSize.min,
            spacing: theme.lg,
            children: columns,
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: theme.xxl,
            children: columns,
          );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, window]),
    builder: (context, _) {
      final theme = at.theme;
      return Padding(
        padding: EdgeInsets.all(theme.sm),
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, room) => GateScroll(
                  name: at.monitor.name,
                  center: true,
                  warn: state.check.home.warn,
                  child: _columns(room.maxWidth),
                ),
              ),
            ),
            const Positioned(right: 0, bottom: 0, child: KuhyCredit()),
            // A failure never ends the lock, so it has to show.
            if (window.failed)
              Positioned(
                left: 0,
                top: 0,
                child: Picto.warn.sign(
                  theme,
                  size: 32,
                  color: context.statusColors.danger,
                ),
              ),
            Positioned(
              right: 0,
              top: 0,
              child: line(theme, [
                if (isDemo)
                  OutlinedButton(
                    onPressed: () => unawaited(window.close()),
                    child: const Icon(Icons.close, semanticLabel: 'Close'),
                  ),
                if (onEnd case final onEnd?)
                  OutlinedButton(
                    onPressed: onEnd,
                    child: Picto.end.sign(
                      theme,
                      size: 32,
                      color: context.statusColors.danger,
                    ),
                  ),
              ]),
            ),
          ],
        ),
      );
    },
  );
}
