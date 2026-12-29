import 'dart:convert';

import 'package:book_guard_app/src/app.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/home_start.dart';
import 'package:book_guard_app/src/journal.dart';
import 'package:book_guard_app/src/login_store.dart';
import 'package:book_guard_app/src/screens/home_nav_bar.dart';
import 'package:book_guard_app/src/screens/library_tab.dart';
import 'package:book_guard_app/src/screens/read_tab.dart';
import 'package:book_guard_app/src/screens/status_tab.dart';
import 'package:book_guard_app/src/snapshot.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_api.dart';
import '../support/finders_a.dart';

/// A snapshot whose book was read up to [latest] of 300 pages.
Map<String, Object?> _snapshot({int? latest, int? pages = 300, int? open}) => {
  'book': {
    'isbn': '9788368380002',
    'title': 'T',
    'pages': pages,
    'latest_page': latest,
  },
  'open_start': open == null ? null : {'page': open},
};

void main() {
  late FakeApi api;

  setUp(() => api = FakeApi());

  Future<void> cache(Object? snapshot) =>
      api.store.write(snapshotFile, utf8.encode(jsonEncode(snapshot)));

  Future<HomeTab> opensOn() async => (await api.homeStart()).tab;

  group('homeStart', () {
    test('a first run opens on Status', () async {
      expect(await opensOn(), HomeTab.status);
    });

    test('a begun book opens on Read, whatever tab was last', () async {
      await api.keepTab(HomeTab.library);
      await cache(_snapshot(latest: 120));
      final start = await api.homeStart();
      expect(start.tab, HomeTab.read);
      expect(start.state?.book?.latestPage, 120);
      await cache(_snapshot(latest: 120, pages: null));
      expect(await opensOn(), HomeTab.read);
    });

    test('no book, a new one or a finished one: the last tab', () async {
      await api.keepTab(HomeTab.library);
      for (final snapshot in [
        {'book': null},
        _snapshot(),
        _snapshot(latest: 300),
      ]) {
        await cache(snapshot);
        expect(await opensOn(), HomeTab.library, reason: '$snapshot');
      }
    });

    test('an open start opens on Read', () async {
      await cache(_snapshot(open: 300, latest: 300));
      expect(await opensOn(), HomeTab.read);
    });

    test('a finished book whose summary is due opens on Read', () async {
      await cache({
        ..._snapshot(latest: 300),
        'sessions': [
          {
            'id': 'session:a-b',
            'status': 'needs-quiz',
            'start_page': 280,
            'end_page': 300,
          },
        ],
      });
      expect(await opensOn(), HomeTab.read);
    });

    test('a start only the phone knows of opens on Read', () async {
      await cache(_snapshot());
      await api.journal.add(
        JournalEntry(
          name: 'start_1.jpg',
          label: 'start',
          sha: 'a' * 64,
          takenAt: DateTime.utc(2026, 12, 29, 10),
          page: 1,
        ),
      );
      expect(await opensOn(), HomeTab.read);
    });

    test('an unreadable snapshot opens on Status and is logged', () async {
      await cache(['not', 'a', 'map']);
      expect(await opensOn(), HomeTab.status);
      expect(await api.errors.diagnostics(), contains('tab'));
    });

    test('an unknown tab name opens on Status', () async {
      await api.store.write(tabFile, utf8.encode('gone'));
      expect(await opensOn(), HomeTab.status);
    });
  });

  group('the app', () {
    setUp(
      () => FlutterSecureStorage.setMockInitialValues({
        'dufs_url': 'https://h',
        'dufs_user': 'u',
        'dufs_password': 'p',
      }),
    );

    Future<void> launch(WidgetTester tester) async {
      await tester.pumpWidget(
        BookGuardApp(
          key: UniqueKey(),
          desktop: false,
          loginStore: LoginStore(),
          apiFactory: (_) => api,
        ),
      );
      addTearDown(() => tester.pumpWidget(const SizedBox()));
    }

    testWidgets('the first frame on Read already offers the stop', (
      tester,
    ) async {
      await cache(_snapshot(latest: 120, open: 121));
      await launch(tester);
      while (find.byType(HomeNavBar).evaluate().isEmpty) {
        await tester.pump();
      }
      expect(find.byType(ReadTab), findsOneWidget);
      expect(
        tester.widget<ReadTab>(find.byType(ReadTab)).state?.openStart,
        121,
      );
    });

    testWidgets('a new start opens on the last tab used', (tester) async {
      await launch(tester);
      await settle(tester);
      expect(find.byType(StatusTab), findsOneWidget);
      await tester.tap(navTab(Icons.local_library));
      await settle(tester);
      await launch(tester);
      await settle(tester);
      expect(find.byType(LibraryTab), findsOneWidget);
    });

    testWidgets('closed by Android on another tab, it comes back there', (
      tester,
    ) async {
      await cache(_snapshot(latest: 120));
      await launch(tester);
      await settle(tester);
      expect(find.byType(ReadTab), findsOneWidget);
      await tester.tap(navTab(Icons.insights));
      await settle(tester);
      await tester.restartAndRestore();
      await settle(tester);
      expect(find.byType(StatusTab), findsOneWidget);
    });
  });
}
