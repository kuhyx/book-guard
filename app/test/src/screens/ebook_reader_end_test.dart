import 'dart:convert';

import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ebook_fixture.dart';
import '../../support/fake_api.dart';
import '../../support/finders_book.dart';
import '../../support/reader_harness.dart';

/// The last screen can't be scrolled up: its end on screen is the book read
/// to the end (kuhy, 2027-01-01: 215/216 at the very bottom).
void main() {
  late FakeApi api;
  late ReaderHarness reader;

  setUp(() async {
    api = FakeApi()..files.addAll(ebookFiles());
    final ebook = (await api.syncEbook(ebookIsbn, ebookState().book!.ebook!))!;
    reader = ReaderHarness(api, ebook, DateTime.utc(2026, 10, 23, 18));
  });

  EbookMap map() => reader.ebook.map;

  Future<List<Map<String, dynamic>>> sent() async => [
    for (final name in await api.store.list('outbox/'))
      if (name.endsWith('.body'))
        jsonDecode(utf8.decode((await api.store.read(name))!))
            as Map<String, dynamic>,
  ];

  void pass(Duration time) => reader.now = reader.now.add(time);

  Future<void> states(WidgetTester tester, List<AppLifecycleState> all) async {
    all.forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  Future<void> leaveApp(WidgetTester tester) => states(tester, [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]);

  Future<void> comeBack(WidgetTester tester) => states(tester, [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]);

  /// Opens on page 34 and pages on to the bottom.
  Future<void> readToBottom(WidgetTester tester) async {
    await reader.open(tester, latestPage: 34);
    await reader.forward(tester, 15);
  }

  testWidgets('read to the bottom: the last page counts', (tester) async {
    await readToBottom(tester);
    final top = reader.shown(tester);
    expect(map().pageAt(top) - 34, 5, reason: 'its top leaves a page out');
    pass(const Duration(hours: 1));
    await reader.swipeOut(tester);
    expect((await sent()).single['end_offset'], map().end);
    final done = reader.closedWith!;
    expect(done.info.endPage, 39, reason: 'there is no page 40');
    expect(done.info.pages, 6, reason: 'pages 34 to 39');
    expect(await api.readingPosition(ebookIsbn), top, reason: 'opens there');
  });

  testWidgets('a screen before the bottom counts to its top', (tester) async {
    await readToBottom(tester);
    await reader.tapSide(tester, right: false);
    final top = reader.shown(tester);
    pass(const Duration(hours: 1));
    await reader.swipeOut(tester);
    expect((await sent()).single['end_offset'], top);
  });

  testWidgets('opened again, it shows the same and counts nothing twice', (
    tester,
  ) async {
    await readToBottom(tester);
    final top = reader.shown(tester);
    pass(const Duration(hours: 1));
    await reader.swipeOut(tester);
    for (final away in const [Duration(minutes: 2), Duration(days: 1)]) {
      pass(away);
      await reader.open(tester, latestPage: 39);
      expect(reader.shown(tester), top);
      pass(const Duration(hours: 1));
      await reader.swipeOut(tester);
      expect(reader.closedWith, isNull);
      expect(cueOf(CueKind.warn), findsNothing);
    }
    expect(await sent(), hasLength(1));
  });

  testWidgets('the app left at the bottom and back: counted once', (
    tester,
  ) async {
    await readToBottom(tester);
    pass(const Duration(hours: 1));
    await leaveApp(tester);
    expect((await sent()).single['end_offset'], map().end);
    await comeBack(tester);
    pass(const Duration(hours: 1));
    await reader.swipeOut(tester);
    expect(await sent(), hasLength(1));
    expect(reader.closedWith!.info.pages, 6);
  });

  testWidgets('the last screen never makes the read before it too fast', (
    tester,
  ) async {
    await readToBottom(tester);
    final top = reader.shown(tester);
    // Just enough for the pages above the last screen.
    pass(Duration(seconds: 35 * (map().pageAt(top) - 34)));
    await reader.swipeOut(tester);
    expect((await sent()).single['end_offset'], top);
    // The rest still counts, once it is read.
    pass(const Duration(hours: 1));
    await reader.open(tester, latestPage: map().pageAt(top));
    expect((await api.readingStart(ebookIsbn))!.offset, top);
    pass(const Duration(minutes: 3));
    await reader.swipeOut(tester);
    expect(await sent(), hasLength(2));
    expect((await sent()).map((r) => r['end_offset']), contains(map().end));
  });

  testWidgets('the end of the story counts with the notes after it', (
    tester,
  ) async {
    final text = '$ebookText\n\n↑ ${'note ' * 2000}'.trim();
    final json = ebookMapJson(text: text)
      ..['end'] = ebookText.length
      ..['knots'] = [
        [0, 10.0],
        [ebookText.length, 40.0],
      ];
    reader = ReaderHarness(
      api,
      Ebook(EbookMap.fromJson(json)!, text),
      reader.now,
    );
    await reader.open(tester, latestPage: 34);
    int? read() => reader.scroll(tester).readOffset(map().end);
    for (var i = 0; i < 15 && read() != map().end; i++) {
      await reader.forward(tester);
    }
    expect(reader.shown(tester), lessThan(map().end));
    expect(read(), map().end);
    await reader.forward(tester, 2); // on into the notes
    expect(read(), greaterThan(map().end));
    pass(const Duration(hours: 1));
    await reader.swipeOut(tester);
    expect(reader.closedWith!.info.endPage, 39);
  });
}
