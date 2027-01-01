/// The screens and dialogs behind a button, against WCAG 2.2 level AAA.
library;

import 'dart:async';

import 'package:book_guard_app/src/app.dart';
import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/library.dart';
import 'package:book_guard_app/src/login_store.dart';
import 'package:book_guard_app/src/page_number.dart';
import 'package:book_guard_app/src/screens/book_file_panel.dart';
import 'package:book_guard_app/src/screens/edit_book_screen.dart';
import 'package:book_guard_app/src/screens/home_screen.dart';
import 'package:book_guard_app/src/screens/icon_pickers.dart';
import 'package:book_guard_app/src/screens/note_editor.dart';
import 'package:book_guard_app/src/screens/photo_review.dart';
import 'package:book_guard_app/src/screens/reading_settings.dart';
import 'package:book_guard_app/src/screens/report_dialog.dart';
import 'package:book_guard_app/src/screens/settings_screen.dart';
import 'package:book_guard_app/src/screens/type_page_dialog.dart';
import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/ebook_fixture.dart';
import 'support/fake_api.dart';
import 'support/fake_reader.dart';
import 'support/finders_read.dart';
import 'support/fit_support.dart';
import 'support/reader_harness.dart';
import 'support/roboto.dart';

const _book = BookInfo(
  isbn: '9788368380002',
  title: 'Cesarz',
  author: 'Sheridan',
  pages: 406,
  hasFile: false,
  chapters: [ChapterInfo(start: 9, title: 'Wstęp')],
);

Future<void> _show(WidgetTester t, Widget screen) async {
  pixel6a(t);
  await t.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      scrollBehavior: appScrollBehavior,
      home: screen,
    ),
  );
  await settle(t, 20);
  addTearDown(() => t.pumpWidget(const SizedBox()));
}

/// The dialog [open] shows, over an empty page.
Future<void> _dialog(
  WidgetTester t,
  Future<Object?> Function(BuildContext) open,
) async {
  await _show(
    t,
    Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () => unawaited(open(context)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await settle(t, 20);
  await expectWcagAaa(t);
}

void main() {
  setUpAll(loadRoboto);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('settings: empty, and saved empty', (t) async {
    await _show(
      t,
      SettingsScreen(store: LoginStore(), onSaved: () async {}, api: FakeApi()),
    );
    await expectWcagAaa(t);
    await t.tap(spoken('Save').first);
    await settle(t, 20);
    await expectWcagAaa(t);
  });

  testWidgets('reading settings', (t) async {
    await _show(t, ReadingSettingsScreen(api: FakeApi()));
    await expectWcagAaa(t);
  });

  testWidgets('edit book', (t) async {
    await _show(t, EditBookScreen(api: FakeApi(), book: _book));
    await expectWcagAaa(t);
  });

  testWidgets('date picker', (t) async {
    await _dialog(
      t,
      (context) => showIconDatePicker(
        context: context,
        initialDate: DateTime.utc(2026, 11, 10),
        firstDate: DateTime.utc(2026, 10, 12),
        lastDate: DateTime.utc(2026, 12, 3),
      ),
    );
  });

  testWidgets('time range picker', (t) async {
    await _dialog(
      t,
      (context) => showIconTimeRangePicker(
        context: context,
        initialStart: const TimeOfDay(hour: 18, minute: 0),
        initialEnd: const TimeOfDay(hour: 19, minute: 30),
      ),
    );
  });

  testWidgets('type the page', (t) async {
    await _dialog(
      t,
      (context) => showDialog<int>(
        context: context,
        builder: (_) => const TypePageDialog(initial: 42),
      ),
    );
  });

  testWidgets('report a wrong reading', (t) async {
    await _dialog(
      t,
      (context) => showDialog<(int?, String)>(
        context: context,
        builder: (_) => const ReportDialog(reason: 'no page number'),
      ),
    );
  });

  testWidgets('note editor', (t) async {
    await _dialog(
      t,
      (context) => editNote(
        context,
        book: LibraryBook.fromJson(
          (fitLibrary()['books'] as List<dynamic>).first
              as Map<String, dynamic>,
        ),
        newId: () => 'n1',
      ),
    );
  });

  testWidgets('book file formats', (t) async {
    await _dialog(t, showBookFormats);
  });

  testWidgets('photo review, and its keypad', (t) async {
    final scan = fakeScan([
      (3, (left: 18, top: 4, right: 22, bottom: 8)),
      (51, (left: 17, top: 54, right: 23, bottom: 58)),
    ]);
    await _show(
      t,
      PhotoReview(
        bytes: scan.preview,
        scan: scan,
        reader: FakeReader(scan),
        context: const PageContext(),
      ),
    );
    await expectWcagAaa(t);
  });

  testWidgets('the in-app reader', (t) async {
    final api = FakeApi()..files.addAll(ebookFiles());
    final ebook = (await api.syncEbook(ebookIsbn, ebookState().book!.ebook!))!;
    final reader = ReaderHarness(api, ebook, DateTime.utc(2026, 10, 23, 18));
    pixel6a(t);
    await reader.open(t);
    addTearDown(() => t.pumpWidget(const SizedBox()));
    await expectWcagAaa(t);
  });

  for (final tab in ['book', 'library']) {
    testWidgets('$tab: offline', (t) async {
      await openHome(t, tab, offline: true);
      await expectWcagAaa(t);
    });
  }

  testWidgets('nothing yet: every tab empty', (t) async {
    await _show(
      t,
      HomeScreen(
        api: FakeApi(),
        desktop: false,
        reader: FakeReader(null),
        refreshEvery: const Duration(hours: 1),
      ),
    );
    await expectWcagAaa(t);
    for (final tab in ['read', 'book', 'library']) {
      await t.tap(
        find.descendant(of: find.byType(NavigationBar), matching: spoken(tab)),
      );
      await settle(t, 20);
      await expectWcagAaa(t);
    }
  });
}
