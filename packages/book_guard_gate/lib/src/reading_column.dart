/// The state of the reading: the book, the counts, what to do, and the last
/// sessions.
library;

import 'dart:math';

import 'package:book_guard_gate/src/bits.dart';
import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:design_system/design_system.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';

const _recent = 4;

/// What is only read.
class ReadingColumn extends StatelessWidget {
  /// Draws [state].
  const new(this.state, this.theme, {super.key});

  /// What all monitors share.
  final GateState state;

  /// The sizes.
  final GateTheme theme;

  Widget _gauge(BuildContext context, Gauge gauge) {
    final (:icon, :value, :total, :mark, :done) = gauge;
    final color = done
        ? context.statusColors.success
        : icon == Picto.debt
        ? context.statusColors.danger
        : Theme.of(context).colorScheme.primary;
    return line(theme, [
      icon.sign(theme, color: color),
      Bar(value, total, mark: mark, color: color, theme: theme),
      Text('$value/$total', style: theme.body(kText, bold: true)),
      if (done) Picto.ok.sign(theme, color: context.statusColors.success),
    ]);
  }

  Widget _chore(BuildContext context, Chore chore) => line(theme, [
    chore.icon.sign(
      theme,
      size: 32,
      color: Theme.of(context).colorScheme.primary,
    ),
    Text(
      chore.number,
      style: theme.subtitle(Theme.of(context).colorScheme.primary, bold: true),
    ),
    if (chore.badge case final badge?)
      badge.sign(theme, size: 32, color: Theme.of(context).colorScheme.primary),
  ]);

  Widget _session(BuildContext context, SessionView view) {
    final row = sessionRow(view);
    return line(theme, [
      for (final text in [row.pages, row.size, row.when])
        Text(text, style: theme.label(kMuted)),
      row.mark.sign(
        theme,
        size: 20,
        color: row.mark == Picto.ok ? context.statusColors.success : kMuted,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final snap = state.snap;
    final book = snap.book;
    final pages = book?.pages ?? 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line(theme, [
          if (state.isLocked)
            Picto.lock.sign(theme, size: 56, color: context.statusColors.danger)
          else
            Picto.unlock.sign(
              theme,
              size: 56,
              color: context.statusColors.success,
            ),
          Picto.book.sign(
            theme,
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
        ]),
        Padding(
          padding: EdgeInsets.symmetric(vertical: theme.sm),
          child: Text(
            '${book?.label ?? '?'}${pages == 0 ? '' : '  ▤$pages'}',
            style: theme.subtitle(kText),
          ),
        ),
        for (final gauge in state.gauges) _gauge(context, gauge),
        for (final chore in snap.chores) _chore(context, chore),
        for (final view in snap.sessions.skip(
          max(0, snap.sessions.length - _recent),
        ))
          _session(context, view),
      ],
    );
  }
}
