/// What can be done: to send a summary, or to spend an escape.
library;

import 'dart:async';

import 'package:book_guard_gate/src/bits.dart';
import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';

const _summaryLines = 7;

/// The fields.
class AnswerColumn extends StatelessWidget {
  /// Draws [state]; the keys start here with [isFirst].
  const new(this.state, this.theme, {required this.isFirst, super.key});

  /// What all monitors share.
  final GateState state;

  /// The sizes.
  final GateTheme theme;

  /// Whether it is on the first monitor.
  final bool isFirst;

  void _submit() => unawaited(state.submit());

  /// The pages that the next summary is for.
  Widget _asked() {
    final asked = state.snap.chores
        .where((chore) => chore.icon == Picto.pencil)
        .firstOrNull;
    return line(theme, [
      Picto.pencil.sign(theme, color: kMuted),
      Text(asked?.number ?? '', style: theme.body(kMuted)),
    ]);
  }

  Widget _length() => ListenableBuilder(
    listenable: state.summary,
    builder: (context, _) {
      final size = state.summary.text.trim().runes.length;
      final isLong = size >= minSummaryChars;
      return line(theme, [
        Semantics(
          label: 'Length',
          value: '$size of $minSummaryChars',
          child: Bar(
            size,
            minSummaryChars,
            color: isLong
                ? context.statusColors.success
                : Theme.of(context).colorScheme.primary,
            theme: theme,
          ),
        ),
        if (isLong) Picto.ok.sign(theme, color: context.statusColors.success),
      ]);
    },
  );

  Widget _feedback(BuildContext context) {
    if (state.isGrading) {
      return const AppProgress(semanticsLabel: 'Grading the summary');
    }
    final said = state.feedback;
    if (said == null) return const SizedBox();
    final isGood = said.icon == Picto.ok;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: theme.sm,
      children: [
        said.icon.sign(
          theme,
          size: 32,
          color: isGood
              ? context.statusColors.success
              : context.statusColors.danger,
        ),
        Expanded(child: Text(said.detail, style: theme.body(kText))),
      ],
    );
  }

  Widget _escapes(BuildContext context) {
    final left = state.snap.escapesLeft;
    return Semantics(
      label: '$left of $escapesPerMonth',
      child: line(theme, [
        Picto.escape.sign(theme, color: context.statusColors.danger),
        for (var at = 0; at < escapesPerMonth; at++)
          Icon(
            at < left ? Icons.circle : Icons.circle_outlined,
            size: 18 * theme.density,
            color: context.statusColors.danger,
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: theme.sm,
    children: [
      _asked(),
      CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              _submit,
        },
        child: GateField(
          controller: state.summary,
          label: 'Summary',
          lines: _summaryLines,
          autofocus: isFirst,
          theme: theme,
        ),
      ),
      _length(),
      FilledButton(
        onPressed: _submit,
        child: const Icon(Icons.check, semanticLabel: 'Send the summary'),
      ),
      Semantics(liveRegion: true, child: _feedback(context)),
      SizedBox(height: theme.sm),
      _escapes(context),
      GateField(
        controller: state.escape,
        label: 'Skip',
        onSubmitted: () => unawaited(state.spendEscape()),
        theme: theme,
      ),
    ],
  );
}
