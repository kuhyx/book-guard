/// A key for what a long press does (WCAG 2.1.3).
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Runs [onHold] on the menu key, or Shift+F10, while [child] has the focus.
class KeyHold extends StatelessWidget {
  /// Wraps [child].
  const new({required this.onHold, required this.child, super.key});

  /// What a long press does.
  final VoidCallback onHold;

  /// The part that takes the long press.
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.contextMenu): onHold,
      const SingleActivator(LogicalKeyboardKey.f10, shift: true): onHold,
    },
    child: child,
  );
}
