import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/screens/ebook_entry.dart';
import 'package:book_guard_app/src/screens/ebook_reader.dart';
import 'package:book_guard_app/src/screens/reading_settings.dart';
import 'package:book_guard_app/src/screens/summary_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ebook_fixture.dart';
import '../../support/fake_api.dart';
import '../../support/finders_book.dart';
import '../../support/states.dart';

void main() {
  late FakeApi api;
  late int changed;
  late DateTime now;

  setUp(() {
    api = FakeApi()..files.addAll(ebookFiles());
    changed = 0;
    now = DateTime.utc(2026, 10, 23, 18);
  });

  Future<void> pump(
    WidgetTester tester,
    GuardState state, {
    int? paperStart,
  }) async {
    await pumpTab(
      tester,
      ListView(
        children: [
          EbookEntry(
            api: api,
            state: state,
            paperStart: paperStart,
            onChanged: () async => changed++,
            clock: () => now,
          ),
        ],
      ),
    );
    await settle(tester);
  }

  testWidgets('nothing without a page map', (tester) async {
    await pump(tester, sampleState());
    expect(iconLabeled('Read in app'), findsNothing);
    await pump(tester, ebookState(reader: false));
    expect(iconLabeled('Read in app'), findsNothing);
    await pump(tester, GuardState.fromJson(const {}));
    expect(iconLabeled('Read in app'), findsNothing);
  });

  testWidgets('downloads the book and opens the reader', (tester) async {
    await pump(tester, ebookState(latestPage: 20));
    expect(iconLabeled('Read in app'), findsOneWidget);
    expect(find.text('≈ 20'), findsOneWidget);
    await tester.tap(iconLabeled('Read in app'));
    await tester.pumpAndSettle();
    expect(find.byType(EbookReaderScreen), findsOneWidget);
    await tester.binding.handlePopRoute(); // the system back
    await tester.pumpAndSettle();
    expect(find.byType(EbookReaderScreen), findsNothing);
    expect(changed, 1);
  });

  testWidgets('a download glyph shows the book is not downloaded yet', (
    tester,
  ) async {
    api.files.clear();
    await pump(tester, ebookState());
    expect(
      iconLabeled(
        'The book for in-app reading downloads when the PC is reachable',
      ),
      findsOneWidget,
    );
    expect(iconLabeled('Read in app'), findsNothing);
  });

  testWidgets('a running session is continued', (tester) async {
    await api.startReading(
      ReadingStart(
        id: 'abcdef0123456789',
        isbn: ebookIsbn,
        offset: 0,
        startedAt: DateTime.utc(2026, 10, 23, 18),
        textSha: shaOf(ebookText),
      ),
    );
    await pump(tester, ebookState());
    expect(iconLabeled('Continue reading in app'), findsOneWidget);
    expect(iconLabeled('Read in app'), findsNothing);
    // The clock glyph and the start time (local) show beside the reader.
    expect(iconLabeled('Since'), findsOneWidget);
  });

  testWidgets('a start left long ago is not offered to go on with', (
    tester,
  ) async {
    await api.startReading(
      ReadingStart(
        id: 'abcdef0123456789',
        isbn: ebookIsbn,
        offset: 0,
        startedAt: now.subtract(const Duration(minutes: 40)),
        textSha: shaOf(ebookText),
      ).paused(now.subtract(const Duration(minutes: 39))),
    );
    await pump(tester, ebookState());
    expect(iconLabeled('Read in app'), findsOneWidget);
    expect(iconLabeled('Continue reading in app'), findsNothing);
  });

  testWidgets('closing the reader counts the reading, no summary asked', (
    tester,
  ) async {
    await pump(tester, ebookState(latestPage: 20));
    await tester.tap(iconLabeled('Read in app'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
      await tester.pumpAndSettle();
    }
    now = now.add(const Duration(hours: 1));
    await tester.fling(
      find.byType(EbookReaderScreen),
      const Offset(-300, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(find.byType(EbookReaderScreen), findsNothing);
    expect(find.byType(SummaryPanel), findsNothing);
    // The session sent is shown as a glyph and its page range.
    expect(cueGlyph(Icons.chrome_reader_mode), findsOneWidget);
    expect(
      find.descendant(
        of: cueGlyph(Icons.chrome_reader_mode),
        matching: find.textContaining('≈20-'),
      ),
      findsOneWidget,
    );
    expect(changed, 1);
  });

  testWidgets('a book read to its end shows its last page', (tester) async {
    await pump(tester, ebookState(latestPage: 38));
    final map = (await api.cachedEbook(ebookIsbn))!.map;
    await api.savePosition(ebookIsbn, map.offsetAt(38));
    await api.stopReading(
      ReadingStart(
        id: 'r0000001',
        isbn: ebookIsbn,
        offset: map.offsetAt(30),
        startedAt: now,
        textSha: map.textSha,
      ),
      map.end,
      map,
      now.add(const Duration(hours: 1)),
    );
    await pump(tester, ebookState(latestPage: 37));
    expect(find.text('≈ 39'), findsOneWidget);
  });

  testWidgets('the reading settings are a tap away', (tester) async {
    await pump(tester, ebookState(latestPage: 20));
    await tester.tap(iconLabeled('Reading settings'));
    await tester.pumpAndSettle();
    expect(find.byType(ReadingSettingsScreen), findsOneWidget);
  });
}
