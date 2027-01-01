/// Every screen, sheet, dialog, empty and error state against WCAG 2.2 level
/// AAA (kuhy, 2027-01-01).
library;

import 'package:book_guard_app/src/screens/photos_screen.dart';
import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';
import 'support/finders_read.dart';
import 'support/fit_support.dart';
import 'support/roboto.dart';

Future<void> _tap(WidgetTester t, Finder found) async {
  await t.tap(found.first);
  await settle(t, 60);
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await settle(t, 60);
}

void main() {
  setUpAll(loadRoboto);

  testWidgets('status, its pace sheet, all sessions and one session', (
    t,
  ) async {
    await openHome(t, 'status');
    await expectWcagAaa(t);
    await _tap(t, spoken('pace details'));
    await expectWcagAaa(t);
    await _back(t);
    await _tap(t, spoken('all sessions'));
    await expectWcagAaa(t);
    await _back(t);
    await _tap(t, find.text('221-240'));
    await expectWcagAaa(t);
  });

  testWidgets('status: offline', (t) async {
    await openHome(t, 'status', offline: true);
    await expectWcagAaa(t);
  });

  testWidgets('read, photos, a report and a photo', (t) async {
    await openHome(t, 'read', unread: 2);
    await expectWcagAaa(t);
    await _tap(t, spoken('photos'));
    expect(find.byType(PhotosScreen), findsOneWidget);
    await expectWcagAaa(t);
    await _tap(t, spoken('This should not fail'));
    await expectWcagAaa(t);
    await _back(t);
    await t.longPress(find.byKey(const ValueKey('photo-p1.jpg')));
    await settle(t, 60);
    await expectWcagAaa(t);
  });

  testWidgets('read: offline', (t) async {
    await openHome(t, 'read', offline: true);
    await expectWcagAaa(t);
  });

  testWidgets('book', (t) async {
    await openHome(t, 'book');
    await expectWcagAaa(t);
  });

  testWidgets('library, a book, and its sheet', (t) async {
    await openHome(t, 'library');
    await expectWcagAaa(t);
    final book = find.byKey(const ValueKey('book-9780000000000'));
    await t.longPress(book);
    await settle(t, 60);
    await expectWcagAaa(t);
    await _back(t);
    await _tap(t, book);
    await expectWcagAaa(t);
  });
}
