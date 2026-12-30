/// Finders for the Read tab's wordless UI: they match icons, spoken labels
/// and cue kinds, never painted sentences.
library;

import 'package:book_guard_app/src/screens/photo_review.dart';
import 'package:book_guard_app/src/screens/photo_status.dart';
import 'package:book_guard_app/src/screens/pulse_glyph.dart';
import 'package:book_guard_app/src/screens/reject_glyph.dart';
import 'package:book_guard_app/src/screens/wait_glyph.dart';
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// An [Icon] whose spoken label is [label] (the old wording, never painted).
Finder spoken(String label) => find.byWidgetPredicate(
  (w) => w is Icon && w.semanticLabel == label,
  description: 'icon spoken "$label"',
);

/// A [StatusCue] of [kind].
Finder cueOf(CueKind kind) => find.byWidgetPredicate(
  (w) => w is StatusCue && w.cue.kind == kind,
  description: 'StatusCue $kind',
);

/// A [StatusCue] drawing [icon].
Finder cueWith(IconData icon) => find.byWidgetPredicate(
  (w) => w is StatusCue && w.cue.glyph == icon,
  description: 'StatusCue with $icon',
);

/// The reject badge wearing [glyph].
Finder rejected(RejectGlyph glyph) => find.byIcon(glyph.icon);

/// Any [RejectBadge].
Finder anyRejection() => find.byType(RejectBadge);

/// The [PhotoStatusChip] on screen.
Finder photoChip() => find.byType(PhotoStatusChip);

/// A button (any kind) that holds a [spoken] icon.
Finder buttonSpoken(String label) => find.ancestor(
  of: spoken(label),
  matching: find.byWidgetPredicate(
    (w) => w is FilledButton || w is OutlinedButton || w is IconButton,
  ),
);

/// The platform asks for no animation (a pulse stands still, so the
/// frames can settle).
void noAnimations(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// The review screen shows the tick and page [page] on the photo.
Finder chosenPage(int page) => find.descendant(
  of: find.byType(PhotoReview),
  matching: find.descendant(
    of: cueOf(CueKind.ok),
    matching: find.text('$page'),
  ),
);

/// The pulsing viewfinder that asks for a box.
Finder pulse() => find.byType(PulseGlyph);

/// A step being checked: the stage glyph in a spinner, no button (a summary
/// with the grader, a photo on its way).
Finder busyBar() => find.byType(WaitGlyph);

/// Answers a confirmation with a wait: [label] stays off until the wait is
/// over, then it is tapped.
Future<void> confirmAfterWait(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.pump(const Duration(milliseconds: 800));
  expect(tester.widget<FilledButton>(button).onPressed, isNull);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(button);
  await tester.pump();
}

/// [finder] inside the snackbar on screen.
Finder inSnack(Finder finder) =>
    find.descendant(of: find.byType(SnackBar), matching: finder);
