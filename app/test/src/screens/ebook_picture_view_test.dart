import 'dart:convert';

import 'package:book_guard_app/src/ebook_paragraphs.dart';
import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/screens/ebook_picture_view.dart';
import 'package:book_guard_app/src/screens/ebook_picture_zoom.dart';
import 'package:book_guard_app/src/screens/ebook_reader.dart';
import 'package:book_guard_app/src/screens/reading_style.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ebook_fixture.dart';
import '../../support/fake_api.dart';
import '../../support/reader_harness.dart';

/// The smallest picture there is (a 1 x 1 GIF): the list sets the size.
final Uint8List _pixel = base64Decode(
  'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
);

final BookParagraphs _split = BookParagraphs.split(ebookText);

BookPicture _at(int at, {int width = 300, int height = 200}) => BookPicture(
  at: at,
  file: 'ebooks/$ebookIsbn/$at.jpg',
  width: width,
  height: height,
);

/// Before paragraph [i].
BookPicture _before(int i, {int width = 300, int height = 200}) =>
    _at(_split.all[i].start, width: width, height: height);

void main() {
  late FakeApi api;

  setUp(() => api = FakeApi());

  Future<ReaderHarness> open(
    WidgetTester tester,
    List<BookPicture> pictures, {
    int at = 0,
    bool loaded = true,
  }) async {
    if (loaded) api.files.addAll({for (final p in pictures) p.file: _pixel});
    await api.savePosition(ebookIsbn, at);
    final map = EbookMap.fromJson(ebookMapJson())!;
    final reader = ReaderHarness(
      api,
      Ebook(map, ebookText, pictures: pictures),
      DateTime.utc(2026, 10, 23, 18),
    );
    await reader.open(tester);
    return reader;
  }

  Finder view(BookPicture picture) =>
      find.byWidgetPredicate((w) => w is PictureView && w.picture == picture);
  Finder image(BookPicture picture) =>
      find.descendant(of: view(picture), matching: find.byType(PictureImage));
  Rect page(WidgetTester tester) =>
      tester.getRect(find.byType(CustomScrollView));

  testWidgets('a picture stands between its paragraphs, in its shape', (
    tester,
  ) async {
    final picture = _before(1);
    await open(tester, [picture]);
    final box = tester.getRect(image(picture));
    expect(box.size, const Size(300, 200));
    final texts = tester.widgetList<RichText>(find.byType(RichText)).toList();
    final first = tester.getRect(find.byWidget(texts[0]));
    final second = tester.getRect(find.byWidget(texts[1]));
    expect(first.bottom, lessThanOrEqualTo(box.top));
    expect(box.bottom, lessThanOrEqualTo(second.top));
    expect(find.bySemanticsLabel('Picture in the book'), findsOneWidget);
  });

  testWidgets('a huge picture fits the column and one screen', (tester) async {
    final picture = _before(0, width: 3000, height: 9000);
    await open(tester, [picture]);
    final box = tester.getRect(image(picture));
    final line = ReadingStyle.lineOf(ReadingStyle.phoneFont);
    expect(box.height, lessThanOrEqualTo(page(tester).height - 2 * line + 0.1));
    expect(box.width / box.height, closeTo(1 / 3, 0.01), reason: 'its shape');
  });

  testWidgets('opening where a picture stands shows the picture', (
    tester,
  ) async {
    final picture = _before(20);
    await open(tester, [picture], at: picture.at);
    final box = tester.getRect(image(picture));
    expect(box.top, greaterThanOrEqualTo(page(tester).top));
    expect(box.bottom, lessThan(page(tester).bottom));
  });

  testWidgets('paging never skips or cuts a picture, both ways', (
    tester,
  ) async {
    final pictures = [
      for (var i = 1; i < 14; i++) _before(i, width: 500, height: 130 + 37 * i),
    ];
    final reader = await open(tester, pictures);
    final whole = <BookPicture>{};
    // After a turn in [direction] no picture lies across the edge it left:
    // that one was read already. The book's end may stop a turn short.
    void look([int direction = 0]) {
      final edge = page(tester);
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final left = direction > 0 ? edge.top : edge.bottom;
      for (final picture in pictures) {
        if (image(picture).evaluate().isEmpty) continue;
        final box = tester.getRect(image(picture));
        if (box.top >= edge.top - 1 && box.bottom <= edge.bottom + 1) {
          whole.add(picture);
        }
        if (direction == 0 || position.atEdge) continue;
        expect(
          box.top < left - 1 && box.bottom > left + 1,
          isFalse,
          reason: 'turned $direction, a piece of ${picture.file} is left: $box',
        );
      }
    }

    look();
    for (var i = 0; i < 25; i++) {
      await reader.forward(tester);
      look(1);
    }
    expect(whole, pictures.toSet(), reason: 'forward');
    whole.clear();
    look();
    for (var i = 0; i < 40; i++) {
      await reader.tapSide(tester, right: false);
      look(-1);
    }
    expect(whole, pictures.toSet(), reason: 'back');
    expect(reader.shown(tester), 0);
  });

  testWidgets('pictures after the last paragraph are reached', (tester) async {
    final last = _at(ebookText.length);
    final reader = await open(tester, [last], at: _split.all.last.start);
    await reader.forward(tester, 2);
    expect(tester.getRect(image(last)).bottom, lessThan(page(tester).bottom));
  });

  testWidgets('a tap opens it full screen, its button goes back', (
    tester,
  ) async {
    final picture = _before(1);
    final reader = await open(tester, [picture]);
    final here = reader.shown(tester);
    await tester.tapAt(tester.getCenter(view(picture)));
    await tester.pumpAndSettle();
    expect(find.byType(AppPhotoViewer), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(AppPhotoViewer), findsNothing);
    expect(reader.closed, isFalse, reason: 'the session goes on');
    expect(reader.shown(tester), here);
  });

  testWidgets('a long press on its side opens it; keys go back only once', (
    tester,
  ) async {
    final picture = _before(1, width: 700);
    final reader = await open(tester, [picture]);
    for (final key in [
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.audioVolumeDown,
    ]) {
      final box = tester.getRect(image(picture));
      await tester.longPressAt(box.centerLeft + const Offset(8, 0));
      await tester.pumpAndSettle();
      expect(find.byType(AppPhotoViewer), findsOneWidget);
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.byType(AppPhotoViewer), findsNothing);
      expect(reader.closed, isFalse);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(reader.closed, isTrue, reason: 'the reader has the keys back');
  });

  testWidgets('a tap on the side of a picture turns the page', (tester) async {
    final picture = _before(0, width: 760, height: 500);
    final reader = await open(tester, [picture]);
    await reader.forward(tester);
    expect(find.byType(AppPhotoViewer), findsNothing);
    expect(
      tester.getRect(find.byType(EbookReaderScreen)).height,
      greaterThan(0),
    );
    expect(
      image(picture).evaluate().isEmpty ||
          tester.getRect(image(picture)).top < page(tester).top,
      isTrue,
    );
  });

  testWidgets('a picture that is nowhere keeps its room, in grey', (
    tester,
  ) async {
    final picture = _before(1);
    await open(tester, [picture], loaded: false);
    expect(tester.getRect(image(picture)).size, const Size(300, 200));
    expect(find.bySemanticsLabel(RegExp('Picture not loaded')), findsOneWidget);
  });
}
