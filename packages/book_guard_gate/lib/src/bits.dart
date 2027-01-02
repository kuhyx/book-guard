/// The small parts of the screen.
library;

import 'dart:math';

import 'package:book_guard_pc/gate_window.dart';
import 'package:design_system/design_system.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';

/// The colour of plain text.
const Color kText = AppPalette.textOnDark;

/// The colour of text that matters less.
const Color kMuted = AppPalette.mutedOnDark;

/// How wide a column of the screen is, before the density.
const double kColumn = 500;

const double _barWidth = 300;
const double _edge = 1;
const double _markWidth = 3;

/// How a sign is drawn, and what a screen reader says for it.
extension DrawnPicto on Picto {
  /// The icon.
  IconData get drawn => switch (this) {
    Picto.book => Icons.menu_book,
    Picto.camera => Icons.photo_camera,
    Picto.pencil => Icons.edit,
    Picto.lock => Icons.lock,
    Picto.unlock => Icons.lock_open,
    Picto.ok => Icons.check,
    Picto.no => Icons.close,
    Picto.fast => Icons.fast_forward,
    Picto.overlap => Icons.filter_none,
    Picto.sick => Icons.medical_services,
    Picto.retry => Icons.refresh,
    Picto.warn => Icons.warning_amber,
    Picto.month => Icons.calendar_month,
    Picto.day => Icons.wb_sunny,
    Picto.debt => Icons.trending_down,
    Picto.escape => Icons.logout,
    Picto.moon => Icons.nightlight,
    Picto.end => Icons.power_settings_new,
  };

  /// The word for it. It is not on the screen.
  String get spoken => switch (this) {
    Picto.book => 'Book',
    Picto.camera => 'Photo',
    Picto.pencil => 'Write',
    Picto.lock => 'Locked',
    Picto.unlock => 'Open',
    Picto.ok => 'Done',
    Picto.no => 'Refused',
    Picto.fast => 'Fast',
    Picto.overlap => 'Overlap',
    Picto.sick => 'Sick',
    Picto.retry => 'Retry',
    Picto.warn => 'Failed',
    Picto.month => 'Month',
    Picto.day => 'Today',
    Picto.debt => 'Behind',
    Picto.escape => 'Skips',
    Picto.moon => 'Tonight',
    Picto.end => 'End',
  };

  /// The sign, [size] big on a screen of the density 1.
  Widget sign(GateTheme theme, {double size = 24, Color color = kText}) => Icon(
    drawn,
    size: size * theme.density,
    color: color,
    semanticLabel: spoken,
  );
}

/// The parts of one line, side by side.
Widget line(GateTheme theme, List<Widget> children) => Padding(
  padding: EdgeInsets.symmetric(vertical: theme.xs / 2),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    spacing: theme.sm,
    children: children,
  ),
);

/// A track, the part that is done, and a light line where it should be.
class Bar extends StatelessWidget {
  /// [value] of [total] in [color].
  const new(
    this.value,
    this.total, {
    required this.color,
    required this.theme,
    this.mark,
    super.key,
  });

  /// What is done.
  final int value;

  /// What it goes to; with 0 the bar stays empty.
  final int total;

  /// Where it should be now.
  final int? mark;

  /// The colour of the part that is done.
  final Color color;

  /// The sizes.
  final GateTheme theme;

  @override
  Widget build(BuildContext context) {
    final width = _barWidth * theme.density;
    double part(int count) =>
        total == 0 ? 0 : width * min(1, max(0, count / total));
    return ColoredBox(
      color: AppPalette.controlLineDark,
      child: Padding(
        padding: const EdgeInsets.all(_edge),
        child: ColoredBox(
          color: AppPalette.inkRaised1,
          child: SizedBox(
            width: width,
            height: theme.md,
            child: Stack(
              children: [
                Container(width: part(value), color: color),
                if (mark case final mark? when total != 0)
                  Positioned(
                    left: min(part(mark), width - _markWidth),
                    top: 0,
                    bottom: 0,
                    child: const ColoredBox(
                      color: kText,
                      child: SizedBox(width: _markWidth),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A text field that is the same on all monitors.
class GateField extends StatelessWidget {
  /// Shows [controller].
  const new({
    required this.controller,
    required this.label,
    required this.theme,
    this.onSubmitted,
    this.lines = 1,
    this.autofocus = false,
    super.key,
  });

  /// The text.
  final TextEditingController controller;

  /// What a screen reader calls it.
  final String label;

  /// The sizes.
  final GateTheme theme;

  /// Runs on Enter; only in a field of one line.
  final VoidCallback? onSubmitted;

  /// How many lines it shows.
  final int lines;

  /// Whether the keys start here.
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: TextField(
      controller: controller,
      autofocus: autofocus,
      // Else Enter takes the keys from the field.
      onEditingComplete: () {},
      onSubmitted: (_) => onSubmitted?.call(),
      minLines: lines,
      maxLines: lines,
      keyboardType: lines == 1 ? TextInputType.text : TextInputType.multiline,
      style: theme.body(kText),
      decoration: InputDecoration(contentPadding: EdgeInsets.all(theme.sm)),
    ),
  );
}
