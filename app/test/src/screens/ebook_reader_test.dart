import 'dart:convert';

import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/screens/ebook_reader.dart';
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ebook_fixture.dart';
import '../../support/fake_api.dart';
import '../../support/finders_book.dart';
import '../../support/reader_harness.dart';

void main() {
  late FakeApi api;
  late ReaderHarness reader;

  setUp(() async {
    api = FakeApi()..files.addAll(ebookFiles());
    final ebook = (await api.syncEbook(ebookIsbn, ebookState().book!.ebook!))!;
    reader = ReaderHarness(api, ebook, DateTime.utc(2026, 10, 23, 18));
  });

  EbookMap map() => reader.ebook.map;

  /// The `ebook_session` requests queued for the PC, oldest first.
  Future<List<Map<String, dynamic>>> sent() async => [
    for (final name in await api.store.list('outbox/'))
      if (name.endsWith('.body'))
        jsonDecode(utf8.decode((await api.store.read(name))!))
            as Map<String, dynamic>,
  ];

  void pass(Duration time) => reader.now = reader.now.add(time);

  Future<void> leaveApp(WidgetTester tester) async {
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  Future<void> comeBack(WidgetTester tester) async {
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  ReadingStart startAgo(Duration ago, {String id = 'kept0123'}) => ReadingStart(
    id: id,
    isbn: ebookIsbn,
    offset: map().offsetAt(15),
    startedAt: reader.now.subtract(ago),
    textSha: map().textSha,
  );

  testWidgets('the screen is the book text only', (tester) async {
    await reader.open(tester, latestPage: 20);
    expect(find.byType(EbookReaderScreen), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Zbrodnia i kara'), findsNothing);
    expect(find.byType(StatusCue), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('opening starts a session where the position loaded', (
    tester,
  ) async {
    await reader.open(tester, latestPage: 20);
    final start = await api.readingStart(ebookIsbn);
    expect(start, isNotNull);
    expect(map().pageAt(start!.offset), 20);
    expect(start.offset, greaterThan(0));
    expect(start.startedAt, reader.now);
    expect(start.textSha, map().textSha);
  });

  testWidgets('a start from within 6 h is kept (app killed and back)', (
    tester,
  ) async {
    await api.startReading(startAgo(const Duration(hours: 2)));
    await reader.open(tester, latestPage: 20);
    expect((await api.readingStart(ebookIsbn))!.id, 'kept0123');
  });

  testWidgets('a start over 6 h old is dropped for a fresh one', (
    tester,
  ) async {
    await api.startReading(startAgo(const Duration(hours: 7)));
    await reader.open(tester, latestPage: 20);
    final start = (await api.readingStart(ebookIsbn))!;
    expect(start.id, isNot('kept0123'));
    expect(start.startedAt, reader.now);
    expect(map().pageAt(start.offset), 20);
  });

  testWidgets('a right-to-left swipe stops the session at the position', (
    tester,
  ) async {
    await reader.open(tester, latestPage: 20);
    await reader.forward(tester, 4);
    final at = reader.shown(tester);
    reader.now = reader.now.add(const Duration(hours: 1));
    await reader.swipeOut(tester);
    expect(reader.closed, isTrue);
    final done = reader.closedWith!;
    expect(done.startPage, 20);
    expect(done.endPage, map().pageAt(at));
    expect(done.endPage, greaterThan(20));
    expect(await api.readingPosition(ebookIsbn), at);
    expect(await api.readingStart(ebookIsbn), isNull);
    expect((await sent()).single['end_offset'], at);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('less than a page is dropped without a word', (tester) async {
    await reader.open(tester, latestPage: 20);
    reader.now = reader.now.add(const Duration(minutes: 5));
    await reader.swipeOut(tester);
    expect(reader.closed, isTrue);
    expect(reader.closedWith, isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(await api.readingStart(ebookIsbn), isNull);
    expect(await sent(), isEmpty);
  });

  testWidgets('over 6 h since the start is dropped silently', (tester) async {
    await reader.open(tester, latestPage: 20);
    await reader.forward(tester, 4);
    reader.now = reader.now.add(const Duration(hours: 7));
    await reader.swipeOut(tester);
    expect(reader.closedWith, isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(await api.readingStart(ebookIsbn), isNull);
    expect(await sent(), isEmpty);
  });

  testWidgets('flipping through is not saved, a fast-forward glyph says so', (
    tester,
  ) async {
    await reader.open(tester, latestPage: 20);
    await reader.forward(tester, 4);
    reader.now = reader.now.add(const Duration(minutes: 1));
    await reader.swipeOut(tester);
    expect(reader.closedWith, isNull);
    expect(cueGlyph(Icons.fast_forward), findsOneWidget);
    expect(cueOf(CueKind.warn), findsOneWidget);
    expect(await api.readingStart(ebookIsbn), isNull);
    expect(await sent(), isEmpty);
  });

  testWidgets('system back goes through the same stop', (tester) async {
    await reader.open(tester, latestPage: 20);
    await reader.forward(tester, 4);
    reader.now = reader.now.add(const Duration(hours: 1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(reader.closedWith, isNotNull);
    expect(await api.readingStart(ebookIsbn), isNull);
  });

  testWidgets('Escape goes through the same stop', (tester) async {
    await reader.open(tester, latestPage: 20);
    await reader.forward(tester, 4);
    reader.now = reader.now.add(const Duration(hours: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(reader.closedWith, isNotNull);
  });

  group('leaving the app', () {
    testWidgets('sends what was read, without closing the book', (
      tester,
    ) async {
      await reader.open(tester, latestPage: 20);
      await reader.forward(tester, 4);
      final at = reader.shown(tester);
      final since = reader.now;
      pass(const Duration(hours: 1));
      await leaveApp(tester);
      expect(reader.closed, isFalse);
      final request = (await sent()).single;
      expect(request['end_offset'], at);
      expect(request['started_at'], since.toIso8601String());
      expect(request['ended_at'], reader.now.toIso8601String());
      expect(await api.readingStart(ebookIsbn), isNull);
      expect(await api.readingPosition(ebookIsbn), at);
      await comeBack(tester);
    });

    testWidgets('back soon: the reading goes on from there, as one', (
      tester,
    ) async {
      await reader.open(tester, latestPage: 20, paperStart: 18);
      await reader.forward(tester, 4);
      pass(const Duration(hours: 1));
      await leaveApp(tester);
      final first = (await sent()).single;
      pass(const Duration(minutes: 5));
      ScaffoldMessenger.of(tester.element(find.byType(EbookReaderScreen)))
          .removeCurrentSnackBar();
      await comeBack(tester);
      expect(cueGlyph(Icons.photo_camera), findsNothing); // said once
      final next = (await api.readingStart(ebookIsbn))!;
      expect(next.id, isNot(first['session']));
      expect(next.offset, first['end_offset']);
      expect(next.startedAt, reader.now);
      expect(next.before.seconds, 3600);
      await reader.forward(tester, 4);
      pass(const Duration(hours: 1));
      await reader.swipeOut(tester);
      expect(await sent(), hasLength(2));
      expect(reader.closedWith!.startPage, 20); // the whole, both reads
      expect(
        reader.closedWith!.endPage,
        greaterThan(map().pageAt(first['end_offset'] as int)),
      );
    });

    testWidgets('back soon and closed: what was sent is what shows', (
      tester,
    ) async {
      await reader.open(tester, latestPage: 20);
      await reader.forward(tester, 4);
      final at = reader.shown(tester);
      pass(const Duration(hours: 1));
      await leaveApp(tester);
      pass(const Duration(minutes: 5));
      await comeBack(tester);
      await reader.swipeOut(tester);
      expect(await sent(), hasLength(1));
      expect(reader.closedWith!.endPage, map().pageAt(at));
      expect(await api.readingStart(ebookIsbn), isNull);
    });

    testWidgets('back after a long break: a session of its own', (
      tester,
    ) async {
      await reader.open(tester, latestPage: 20);
      await reader.forward(tester, 4);
      pass(const Duration(hours: 1));
      await leaveApp(tester);
      pass(const Duration(hours: 1));
      await comeBack(tester);
      final next = (await api.readingStart(ebookIsbn))!;
      expect(next.before, (pages: 0, seconds: 0));
      await reader.swipeOut(tester);
      expect(reader.closedWith, isNull);
      expect(await sent(), hasLength(1));
    });

    testWidgets('too little to send is kept, the time away not counted', (
      tester,
    ) async {
      await reader.open(tester, latestPage: 20);
      final id = (await api.readingStart(ebookIsbn))!.id;
      final since = reader.now;
      pass(const Duration(minutes: 1));
      await leaveApp(tester);
      expect(await sent(), isEmpty);
      expect((await api.readingStart(ebookIsbn))!.pausedAt, reader.now);
      pass(const Duration(minutes: 9));
      await comeBack(tester);
      final next = (await api.readingStart(ebookIsbn))!;
      expect(next.id, id);
      expect(next.pausedAt, isNull);
      expect(next.startedAt, since.add(const Duration(minutes: 9)));
    });

    testWidgets('while the book closes, nothing is sent twice', (tester) async {
      await reader.open(tester, latestPage: 20);
      await reader.forward(tester, 4);
      pass(const Duration(hours: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await leaveApp(tester);
      await comeBack(tester);
      expect(reader.closed, isTrue);
      expect(await sent(), hasLength(1));
      expect(await api.readingStart(ebookIsbn), isNull);
    });
  });

  testWidgets('starting here names the paper start photo it closed', (
    tester,
  ) async {
    await reader.open(tester, latestPage: 20, paperStart: 18);
    expect(cueGlyph(Icons.photo_camera), findsOneWidget);
    expect(glyphNumber(cueGlyph(Icons.photo_camera), '18'), findsOneWidget);
  });

  testWidgets('a kept session does not re-announce the paper photo', (
    tester,
  ) async {
    await api.startReading(startAgo(const Duration(hours: 1)));
    await reader.open(tester, latestPage: 20, paperStart: 18);
    expect(cueGlyph(Icons.photo_camera), findsNothing);
  });

  testWidgets('immersive while reading, edge to edge after', (tester) async {
    final modes = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          modes.add(call.arguments);
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await reader.open(tester, latestPage: 20);
    expect(modes, [SystemUiMode.immersiveSticky.toString()]);
    await reader.swipeOut(tester);
    expect(modes.last, SystemUiMode.edgeToEdge.toString());
  });

  testWidgets('the font size saved in settings is the one used', (
    tester,
  ) async {
    await api.saveFontSize(26);
    await reader.open(tester, latestPage: 20);
    expect(reader.scroll(tester).widget.fontSize, 26);
  });

  testWidgets('no saved size: 18 on a phone', (tester) async {
    await reader.open(tester, latestPage: 20);
    expect(reader.scroll(tester).widget.fontSize, 18);
  });
}
