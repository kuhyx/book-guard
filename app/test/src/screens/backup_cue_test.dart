import 'package:book_guard_app/src/backup_mirror_none.dart' as none;
import 'package:book_guard_app/src/login_store.dart';
import 'package:book_guard_app/src/screens/backup_cue.dart';
import 'package:book_guard_app/src/screens/home_screen.dart';
import 'package:book_guard_app/src/screens/settings_screen.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_api.dart';
import '../../support/states.dart';

void main() {
  late bool missing;
  late int granted;
  late int asked;

  setUp(() {
    missing = true;
    granted = 0;
    asked = 0;
  });

  BackupCue cue({bool grants = true}) => BackupCue(
    onGranted: () => granted++,
    missing: () async => missing,
    ask: () async {
      asked++;
      if (grants) missing = false;
    },
  );

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(MaterialApp(theme: buildLightTheme(), home: home));
    await settle(tester);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  final button = find.byIcon(Icons.sd_card_alert);

  testWidgets('a tap asks, and the app starts over once', (tester) async {
    await pump(tester, Scaffold(body: cue()));
    expect(button, findsOneWidget);
    await tester.tap(button);
    // Coming back from the system page is a resume of its own.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect((asked, granted), (1, 1));
    expect(button, findsNothing);
  });

  testWidgets('left off, it stays', (tester) async {
    await pump(tester, Scaffold(body: cue(grants: false)));
    await tester.tap(button);
    await settle(tester);
    expect((asked, granted), (1, 0));
    expect(button, findsOneWidget);
  });

  testWidgets('switched on in the system settings counts too', (tester) async {
    await pump(tester, Scaffold(body: cue()));
    missing = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect((asked, granted), (0, 1));
  });

  testWidgets('with the backup on there is nothing to see', (tester) async {
    missing = false;
    await pump(tester, Scaffold(body: cue()));
    expect(button, findsNothing);
    expect(granted, 0);
  });

  testWidgets('it stands on the home bar and on the login page', (
    tester,
  ) async {
    await pump(
      tester,
      HomeScreen(
        api: FakeApi(state: sampleState()),
        desktop: false,
        backupCue: cue(),
      ),
    );
    expect(button, findsOneWidget);
    FlutterSecureStorage.setMockInitialValues({});
    await pump(
      tester,
      SettingsScreen(
        store: LoginStore(),
        onSaved: () async {},
        backupCue: cue(),
      ),
    );
    expect(button, findsOneWidget);
  });

  test('the web build has nothing to back up', () async {
    expect(await none.backupMissing(), isFalse);
    await none.askForBackup();
    expect(await none.openBackupMirror(again: true), isNull);
  });
}
