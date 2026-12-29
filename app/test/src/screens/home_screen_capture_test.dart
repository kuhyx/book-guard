import 'dart:convert';

import 'package:book_guard_app/src/dav_client.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/screens/home_screen.dart';
import 'package:book_guard_app/src/screens/read_tab.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_api.dart';
import '../../support/finders_a.dart';
import '../../support/finders_read.dart';
import '../../support/states.dart';

/// The home screen's part in keeping photos: a camera cut off by a
/// restart, and leaving / returning to the app, both logged.
void main() {
  late FakeApi api;

  setUp(() => api = FakeApi(state: sampleState()));

  Future<void> pump(WidgetTester tester, {LostPhoto? lostPhoto}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: HomeScreen(
          api: api,
          desktop: false,
          refreshEvery: const Duration(seconds: 1),
          lostPhoto: lostPhoto,
        ),
      ),
    );
    await settle(tester);
    // Dispose at the end so the periodic refresh timer is cancelled.
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  testWidgets('a photo the camera kept across a restart is offered', (
    tester,
  ) async {
    await api.captures.launching('a1', 'start');
    await pump(
      tester,
      lostPhoto: () async => ('IMG.jpg', Uint8List.fromList([1])),
    );
    await tester.tap(navTab(Icons.menu_book));
    await settle(tester);
    expect(
      tester.widget<ReadTab>(find.byType(ReadTab)).captures.single.id,
      'a1',
    );
  });

  testWidgets('a start the PC refused stays open and goes up again', (
    tester,
  ) async {
    final at = DateTime.now().subtract(const Duration(minutes: 32));
    await api.journal.add(
      JournalEntry(
        name: 'start_a.jpg',
        label: 'start',
        sha: photoSha(Uint8List(1)),
        takenAt: at,
        page: 31,
      ),
    );
    api.state = GuardState.fromJson(const {
      'photos': [
        {
          'name': 'start_a.jpg',
          'kind': 'page',
          'status': 'rejected',
          'reason': 'no EXIF capture time',
        },
      ],
    });
    await pump(tester);
    await tester.tap(navTab(Icons.menu_book));
    await settle(tester);
    expect(spoken('Stop reading'), findsOneWidget);
    expect(spoken('Start reading'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(api.fetches, greaterThan(1));
    // Once, however often the refusal is seen again.
    expect(api.sent.single.type, 'type_page');
    expect(api.sent.single.body, containsPair('page', 31));
    expect(api.sent.single.body, containsPair('photo', 'start_a.jpg'));
  });

  testWidgets('a failing recovery never stops the app', (tester) async {
    await api.captures.launching('a1', 'start');
    await pump(tester, lostPhoto: () async => throw const DavException('x', 0));
    expect(api.fetches, 1);
    expect(await api.errors.diagnostics(), contains('"stage":"camera"'));
  });

  testWidgets('leaving and returning to the app are logged', (tester) async {
    await pump(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    final events = [
      for (final n in await api.store.list('eventbox/'))
        if (n.endsWith('.body')) utf8.decode((await api.store.read(n))!),
    ];
    expect(events, [
      contains('"event":"paused"'),
      contains('"event":"resumed"'),
    ]);
  });

  testWidgets('a hidden app asks the PC nothing, and asks at once on return', (
    tester,
  ) async {
    await pump(tester);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await settle(tester);
    final left = api.fetches;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(api.fetches, left);
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(api.fetches, left + 1);
  });

  testWidgets('a hidden app goes on while a photo waits to be sent', (
    tester,
  ) async {
    api.offline = true;
    await pump(tester);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await settle(tester);
    final left = api.flushes;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(api.flushes, greaterThan(left));
    api.offline = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final sent = api.flushes;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(api.flushes, sent);
  });
}
