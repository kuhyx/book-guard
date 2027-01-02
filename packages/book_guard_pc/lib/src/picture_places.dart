/// Where the pictures of a PDF are: on its pages, and in its text.
///
/// The text for the app has no pictures, and its places never change: the page
/// map, the sessions and the grading count with them. So each picture has the
/// place of the paragraph that it stands before.
library;

import 'dart:math';

import 'package:book_guard_pc/src/book_text.dart';
import 'package:book_guard_pc/src/stable_sort.dart';
import 'package:python_compat/python_compat.dart';

// In points: a smaller picture is an icon or a line.
const _minSide = 40;
// Pictures that are this near are shown as one.
const _gap = 6;
// A picture over this much of a page with text is the scan of the page.
const _scanShare = 0.85;
// So many signs make a page one with text.
const _scanText = 300;

final _page = RegExp(
  r'<page number="\d+"[^>]*height="(\d+)" width="(\d+)"[^>]*>(.*?)</page>',
  dotAll: true,
);
final _image = RegExp(
  r'<image top="(-?\d+)" left="(-?\d+)" width="(\d+)" height="(\d+)"',
);
final _text = RegExp(
  r'<text top="(-?\d+)"[^>]*height="(\d+)"[^>]*>(.*?)</text>',
  dotAll: true,
);
final _tag = RegExp('<[^>]+>');
final _space = RegExp('[$pythonSpaceClass]+');
final _paragraphEnd = RegExp('\n[$pythonSpaceClass]*\n[$pythonSpaceClass]*');

/// A picture: its page, from 0, its place there in points from the top left
/// corner, and the start of the paragraph in the text that it stands before.
typedef Picture = ({int page, Rectangle<int> place, int at});

typedef _Line = (int bottom, String text);

/// [places] with those that touch made one, from the top down.
List<Rectangle<int>> mergedPlaces(Iterable<Rectangle<int>> places) {
  final out = <Rectangle<int>>[];
  for (var place in places) {
    while (true) {
      final near = out.where((one) => _areNear(one, place)).toList();
      if (near.isEmpty) break;
      near.forEach(out.remove);
      place = near.fold(place, (all, one) => all.boundingBox(one));
    }
    out.add(place);
  }
  return stableSorted(out, (a, b) {
    final top = a.top.compareTo(b.top);
    return top != 0 ? top : a.left.compareTo(b.left);
  });
}

bool _areNear(Rectangle<int> one, Rectangle<int> other) =>
    one.left <= other.right + _gap &&
    other.left <= one.right + _gap &&
    one.top <= other.bottom + _gap &&
    other.top <= one.bottom + _gap;

/// The pictures of a book, with their places in [text], the one for the app.
///
/// [xml] is what `pdftohtml -xml -zoom 1` gives and [raw] what `pdftotext`
/// gives. [text] is [raw] with other spaces, so counting the other signs finds
/// the part of each page.
List<Picture> picturesOf(String xml, String raw, String text) {
  final isSpace = RegExp('[$pythonSpaceClass]');
  final solid = [
    for (var at = 0; at < text.length; at++)
      if (!isSpace.hasMatch(text[at])) at,
  ];
  final starts = [
    0,
    for (final end in _paragraphEnd.allMatches(text)) end.end,
    text.length,
  ];
  final found = <Picture>[];
  final pages = _page.allMatches(xml).toList();
  final words = raw.split('\f');
  var before = 0;
  for (var number = 0; number < min(pages.length, words.length); number++) {
    final page = pages[number];
    final here = words[number].replaceAll(_space, '');
    final body = page[3]!;
    final lines = [
      for (final line in _text.allMatches(body))
        (
          int.parse(line[1]!) + int.parse(line[2]!),
          unescapedHtml(line[3]!.replaceAll(_tag, '')).replaceAll(_space, ''),
        ),
    ];
    final size = Point(int.parse(page[2]!), int.parse(page[1]!));
    for (final place in _shown(body, size, here.length)) {
      final at = before + _charsAbove(place, lines, here);
      final offset = at == 0 ? 0 : solid[at - 1] + 1;
      found.add((
        page: number,
        place: place,
        at: starts.firstWhere((start) => start >= offset),
      ));
    }
    before += here.length;
  }
  return found;
}

/// The pictures of a page that are worth showing, cut to its [size].
List<Rectangle<int>> _shown(String body, Point<int> size, int chars) {
  final places = [
    for (final image in _image.allMatches(body))
      if ([for (var at = 1; at <= 4; at++) int.parse(image[at]!)]
          case [final top, final left, final width, final height]
          when width >= _minSide && height >= _minSide)
        Rectangle.fromPoints(
          Point(max(0, left), max(0, top)),
          Point(min(size.x, left + width), min(size.y, top + height)),
        ),
  ];
  final scan = _scanShare * size.x * size.y;
  return [
    for (final place in mergedPlaces(places))
      if (chars < _scanText || place.width * place.height < scan) place,
  ];
}

/// How many signs of the [page] come before the picture at [place].
int _charsAbove(Rectangle<int> place, List<_Line> lines, String page) {
  final middle = (place.top + place.bottom) / 2;
  final above = lines.where((line) => line.$1 <= middle).toList()
    ..sort((a, b) {
      final bottom = b.$1.compareTo(a.$1);
      return bottom != 0 ? bottom : compareByCodePoint(b.$2, a.$2);
    });
  for (final (_, line) in above) {
    final at = line.isEmpty ? -1 : page.indexOf(line);
    if (at >= 0) return at + line.length;
  }
  return 0;
}
