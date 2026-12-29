import 'dart:async';

import 'package:book_guard_app/main.dart' as entry;
import 'package:book_guard_app/src/app.dart';
import 'package:book_guard_app/src/screens/settings_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('main runs the phone app, which asks for a login first', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    // runApp draws a frame at the time of the last frame. After other tests in
    // the same process that is their time, ahead of this test's own clock.
    // A pump draws nothing unless a frame is due, so ask for one.
    tester.binding.scheduleFrame();
    await tester.pump();
    unawaited(entry.main());
    await settle(tester);
    // Tests run on the VM, so this is the phone build (kIsWeb is false).
    expect(
      tester.widget<BookGuardApp>(find.byType(BookGuardApp)).desktop,
      isFalse,
    );
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
