/// Finds the photographed pages in an ebook of another language.
///
/// A Polish page has no words of an English file, so it is found by its
/// meaning. One such match is weak, so none is trusted alone: the pages have to
/// agree. Measured on 2026-12-29: photos of the same book are 1.6 pages off a
/// line, those of another book 30 to 86.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard/ebook.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/page_map.dart';
import 'package:book_guard_pc/src/page_places.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';

// The model reads no more than this at once.
const _pieceChars = 350;
// A shorter last piece says too little.
const _minPiece = 80;
// Fewer pages can agree by chance.
const _minPages = 4;
// This share of the pages has to be near the line.
const _minAgreeing = 0.75;
// How many pages they may be off it.
const _maxOff = 5.0;
// How far the length of a page may be from the average of the text: pages that
// are close together are near some line in any book, but a steep one.
const _maxStretch = 2.0;

final _spaces = RegExp('[$pythonSpaceClass]+');

/// The points of the page map that [photos] give, each a page and what it says.
///
/// Empty if the pages do not agree: it is another book, or they are too few.
/// Null if the model cannot be used, which says nothing of the book.
Future<List<Knot>?> knotsByMeaning(
  BookIndex index,
  List<(int, String)> photos,
  int? lastPage, {
  required Embed embed,
  GateLog warn = warnOnStderr,
}) async {
  if ({for (final (page, _) in photos) page}.length < _minPages) return [];
  final cut = [for (final (_, text) in photos) _piecesOf(text)];
  final List<Float32List> vectors;
  try {
    vectors = await embed([for (final pieces in cut) ...pieces]);
  } on EmbedderError catch (error) {
    warn('no page map by meaning now: $error');
    return null;
  }
  final located = <PagePlace>[];
  var from = 0;
  for (final (at, (page, _)) in photos.indexed) {
    final to = from + cut[at].length;
    final (:offset, :strength) = _placeOf(vectors.sublist(from, to), index);
    located.add((page: page, offset: offset, strength: strength));
    from = to;
  }
  final knots = knotsFrom(located, least: double.negativeInfinity);
  final average = lastPage != null && lastPage > 0
      ? index.text.length / lastPage
      : pageWindow.toDouble();
  return _agree(knots, located, average) ? knots : [];
}

/// [text] cut at its spaces.
List<String> _piecesOf(String text) {
  final pieces = <String>[];
  var piece = '';
  for (var word in text.split(_spaces).where((one) => one.isNotEmpty)) {
    if (piece.isNotEmpty && piece.length + 1 + word.length > _pieceChars) {
      pieces.add(piece);
      piece = '';
    }
    for (; word.length > _pieceChars; word = word.substring(_pieceChars)) {
      pieces.add(word.substring(0, _pieceChars));
    }
    piece = piece.isEmpty ? word : '$piece $word';
  }
  if (piece.length >= _minPiece || pieces.isEmpty) pieces.add(piece);
  return pieces;
}

/// The window that [pieces], the vectors of a page, fit best.
({double offset, double strength}) _placeOf(
  List<Float32List> pieces,
  BookIndex index,
) {
  final scores = [for (final piece in pieces) _centred(index.likeness(piece))];
  final fits = <double>[];
  final last = max(1, index.text.length - pageWindow + 1);
  for (var start = 0; start < last; start += windowStep) {
    final inside = [
      for (final (at, (from, to)) in index.offsets.indexed)
        if (from + to >= 2 * start && from + to < 2 * (start + pageWindow)) at,
    ];
    var sum = 0.0;
    for (final row in scores) {
      sum += inside.map((at) => row[at]).fold<double>(-1, max);
    }
    fits.add(sum / scores.length);
  }
  final best = bestOf(fits);
  final (:mean, :spread) = spreadOf(fits);
  final middle = best * windowStep + pageWindow / 2;
  return (
    offset: min(middle, index.text.length.toDouble()),
    strength: (fits[best] - mean) / max(spread, 1e-9),
  );
}

// A part that is a little like everything must not win every page.
List<double> _centred(List<double> row) {
  final (:mean, spread: _) = spreadOf(row);
  return [for (final one in row) one - mean];
}

/// Whether the pages tell one story: this book, in its order.
bool _agree(List<Knot> knots, List<PagePlace> located, double average) {
  if (knots.length < _minPages) return false;
  final slope = slopeOf(knots);
  if (slope < average / _maxStretch || slope > average * _maxStretch) {
    return false;
  }
  final off = residualsOf(knots, slope);
  final square =
      off.fold<double>(0, (sum, one) => sum + one * one) / off.length;
  if (sqrt(square) > _maxOff) return false;
  final near = located.where((place) {
    final expected = offsetOn(knots, place.page + 0.5);
    return (place.offset - expected).abs() <= _maxOff * slope;
  }).length;
  return near / located.length >= _minAgreeing;
}
