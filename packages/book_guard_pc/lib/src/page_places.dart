/// Finds a photographed page in the text of the ebook, by its words.
///
/// By the words and not by the meaning: the search by meaning is made for a
/// short stretch and not for a whole book. Measured on 2026-10-23 with 25
/// photos of one book: all were found in order, and a page was 0.84 pages off.
library;

import 'dart:math';

import 'package:book_guard/ebook.dart';
import 'package:book_guard_pc/src/rounding.dart';

/// How many signs are looked at together: a little more than a page.
const pageWindow = 1800;

/// How far apart two such windows begin.
const windowStep = 300;

/// How far above the average a page has to be, in standard deviations.
///
/// Real photos have 11 to 19; a page of another book stays far below.
const minStrength = 6.0;

// Fewer stand out from nothing.
const _minWindows = 2;
// This much of a word is the same in every Polish case of it.
const _stemLetters = 5;
// A text with fewer known words is too little to be found.
const _minStems = 10;
// The windows on each side of the best one that its place is taken from.
const _neighbours = 2;

final _word = RegExp(r'[\p{L}\p{Nl}\p{No}]{4,}', unicode: true);

/// A photographed page that was found: where, and how clearly.
typedef PagePlace = ({int page, double offset, double strength});

String _stemOf(String word) {
  final small = word.toLowerCase();
  return small.length > _stemLetters ? small.substring(0, _stemLetters) : small;
}

/// A text as windows that overlap, each with the words in it.
class StemIndex {
  /// Reads [text] once.
  factory(String text) {
    final starts = [
      for (
        var at = 0;
        at < max(1, text.length - pageWindow + 1);
        at += windowStep
      )
        at,
    ];
    final windows = <String, List<int>>{};
    for (final match in _word.allMatches(text)) {
      final at = match.start;
      final mine = windows.putIfAbsent(_stemOf(match[0]!), () => []);
      // The windows that [at] is in, each once for each word.
      final first = max(0, (at - pageWindow) ~/ windowStep);
      for (var which = first; which < starts.length; which++) {
        if (starts[which] > at) break;
        if (at >= starts[which] + pageWindow) continue;
        if (mine.isEmpty || mine.last < which) mine.add(which);
      }
    }
    return StemIndex._(starts, windows, text.length);
  }

  const new _(this._starts, this._windows, this._length);

  final List<int> _starts;
  final Map<String, List<int>> _windows;
  final int _length;

  /// Where [words], what a photo says, are in the text: the middle of the
  /// page, and how far above the average it is. Null if nothing stands out.
  ({double offset, double strength})? locate(String words) {
    final known = {
      for (final match in _word.allMatches(words)) _stemOf(match[0]!),
    }.where(_windows.containsKey).toList();
    if (known.length < _minStems || _starts.length < _minWindows) return null;
    final scores = List<double>.filled(_starts.length, 0);
    for (final stem in known) {
      final places = _windows[stem]!;
      // A word that is everywhere says little.
      final weight = log(_starts.length / places.length);
      for (final place in places) {
        scores[place] += weight;
      }
    }
    final (:mean, :spread) = spreadOf(scores);
    if (spread == 0) return null;
    final best = bestOf(scores);
    var sum = 0.0;
    var weights = 0.0;
    final last = min(scores.length - 1, best + _neighbours);
    for (var at = max(0, best - _neighbours); at <= last; at++) {
      sum += _starts[at] * scores[at];
      weights += scores[at];
    }
    return (
      offset: min(sum / weights + pageWindow / 2, _length.toDouble()),
      strength: (scores[best] - mean) / spread,
    );
  }
}

/// The average of [values], and their standard deviation.
({double mean, double spread}) spreadOf(List<double> values) {
  final mean = values.fold<double>(0, (sum, one) => sum + one) / values.length;
  final square = values.fold<double>(0, (sum, one) => sum + pow(one - mean, 2));
  return (mean: mean, spread: sqrt(square / values.length));
}

/// Where the largest of [values] is; the first one of some that are equal.
int bestOf(List<double> values) {
  var best = 0;
  for (var at = 1; at < values.length; at++) {
    if (values[at] > values[best]) best = at;
  }
  return best;
}

/// The points of the page map that the photos in [located] give, in the order
/// of reading: only the clear ones, and one for each page.
///
/// A page that was found in the wrong chapter breaks the order. The longest
/// chain that is in order stays, and the strongest of some that are as long.
List<Knot> knotsFrom(
  Iterable<PagePlace> located, {
  double least = minStrength,
}) {
  final pages = <int, List<PagePlace>>{};
  for (final place in located) {
    if (place.strength >= least && place.page >= 1) {
      (pages[place.page] ??= []).add(place);
    }
  }
  final points = [
    for (final page in pages.keys.toList()..sort())
      (
        page: page,
        offset:
            pages[page]!.fold<double>(0, (sum, one) => sum + one.offset) /
            pages[page]!.length,
        strength: pages[page]!.map((one) => one.strength).reduce(max),
      ),
  ];
  return [
    for (final at in _longestRising(points))
      (offset: roundHalfEven(points[at].offset), page: points[at].page + 0.5),
  ];
}

typedef _Chain = ({int length, double strength, int before});

int _compare(_Chain one, _Chain other) {
  final length = one.length.compareTo(other.length);
  if (length != 0) return length;
  final strength = one.strength.compareTo(other.strength);
  return strength != 0 ? strength : one.before.compareTo(other.before);
}

List<int> _longestRising(List<PagePlace> points) {
  final best = <_Chain>[];
  for (final (at, point) in points.indexed) {
    var chain = (length: 1, strength: point.strength, before: -1);
    for (var old = 0; old < at; old++) {
      if (points[old].offset >= point.offset) continue;
      final longer = (
        length: best[old].length + 1,
        strength: best[old].strength + point.strength,
        before: old,
      );
      if (_compare(longer, chain) > 0) chain = longer;
    }
    best.add(chain);
  }
  var tip = -1;
  for (final (at, chain) in best.indexed) {
    if (tip < 0 ||
        _compare(
              (length: chain.length, strength: chain.strength, before: 0),
              (
                length: best[tip].length,
                strength: best[tip].strength,
                before: 0,
              ),
            ) >
            0) {
      tip = at;
    }
  }
  final chosen = <int>[];
  for (; tip >= 0; tip = best[tip].before) {
    chosen.add(tip);
  }
  return chosen.reversed.toList();
}
