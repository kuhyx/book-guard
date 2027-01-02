/// Makes the page map of a book: which page of the paper copy each place in
/// the text of the ebook is.
///
/// The ebook is often another edition or a translation, so the photographed
/// pages are the bridge: each is found in the text, and between two of them
/// the pages are as long as each other. All of it is an estimate.
library;

import 'dart:math';

import 'package:book_guard/ebook.dart';
import 'package:book_guard_pc/src/page_places.dart';
import 'package:book_guard_pc/src/rounding.dart';
import 'package:book_guard_pc/src/story.dart';

// So many pages have to be found before any is estimated.
const _minKnots = 3;

/// A new page map.
typedef BuiltMap = ({
  List<Knot> knots,
  int start,
  int end,
  int? lastPage,
  int photos,
  List<double> residuals,
  double slope,
});

/// The map of [text] from [photos], each a page and what it says; null if too
/// few of them are found in order.
BuiltMap? buildMap(String text, List<(int, String)> photos, int? lastPage) {
  final index = StemIndex(text);
  return mapFrom(
    text,
    knotsFrom([
      for (final (page, words) in photos)
        if (index.locate(words) case (:final offset, :final strength))
          (page: page, offset: offset, strength: strength),
    ]),
    lastPage,
  );
}

/// The map through [knots]; null for too few of them.
///
/// The start of the story is put back from the first photo, and not before
/// page 1. Its end is the end of [lastPage] if that is known.
BuiltMap? mapFrom(String text, List<Knot> knots, int? lastPage) {
  if (knots.length < _minKnots) return null;
  final slope = slopeOf(knots);
  final (first, last) = (knots.first, knots.last);
  var (start, end) = storyBounds(text);
  // A story that seems to start after the first photo, or to end before the
  // last one, is the whole text.
  if (start >= first.offset) start = 0;
  if (end <= last.offset) end = text.length;
  final opening = first.page - (first.offset - start) / slope;
  final closing = lastPage != null && lastPage > 0 && lastPage + 1 > last.page
      ? (lastPage + 1).toDouble()
      : last.page + (end - last.offset) / slope;
  return (
    knots: [
      (offset: start, page: max<double>(opening, 1)),
      ...knots,
      (offset: end, page: closing),
    ],
    start: start,
    end: end,
    lastPage: lastPage,
    photos: knots.length,
    residuals: residualsOf(knots, slope),
    slope: roundTo(slope, 3),
  );
}

/// How many signs a page has: the slope of the line through [knots].
double slopeOf(List<Knot> knots) {
  final pages =
      knots.fold<double>(0, (sum, one) => sum + one.page) / knots.length;
  final offsets =
      knots.fold<double>(0, (sum, one) => sum + one.offset) / knots.length;
  var both = 0.0;
  var square = 0.0;
  for (final knot in knots) {
    both += (knot.page - pages) * (knot.offset - offsets);
    square += (knot.page - pages) * (knot.page - pages);
  }
  return both / square;
}

/// How many pages each inner one of [knots] is from where the others put it.
List<double> residualsOf(List<Knot> knots, double slope) => [
  for (var at = 1; at < knots.length - 1; at++)
    roundTo(
      (knots[at].offset -
              offsetOn([
                ...knots.take(at),
                ...knots.skip(at + 1),
              ], knots[at].page)) /
          slope,
      2,
    ),
];

/// Where [page] is on the lines through [knots]; flat outside of them.
double offsetOn(List<Knot> knots, double page) {
  if (page <= knots.first.page) return knots.first.offset.toDouble();
  if (page >= knots.last.page) return knots.last.offset.toDouble();
  final next = knots.indexWhere((knot) => knot.page > page);
  final (a, b) = (knots[next - 1], knots[next]);
  final slope = (b.offset - a.offset) / (b.page - a.page);
  return slope * (page - a.page) + a.offset;
}

/// [map] as the files have it.
Map<String, Object?> mapToJson(BuiltMap map) => {
  'schema': 1,
  'knots': [
    for (final knot in map.knots) [knot.offset, knot.page],
  ],
  'start': map.start,
  'end': map.end,
  'last_page': map.lastPage,
  'photos': map.photos,
  'residuals': map.residuals,
  'slope': map.slope,
};
