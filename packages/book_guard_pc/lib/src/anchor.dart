/// Finds what was read: the text of the book between the photos.
///
/// The page numbers of the paper copy mean nothing in the file, so the text of
/// the photos is what counts. If the places do not make sense, the grader
/// judges by the photos and by what it knows of the book, and says so.
library;

import 'dart:math';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/rounding.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:python_compat/python_compat.dart';

/// A photo with less text than this cannot be found in the book.
const minAnchorChars = 80;

/// Why a stretch that was read in the app needs no photos.
const ebookReason = 'read in the app';

// A weaker match is a guess.
const _minScore = 0.55;
// A printed page has 1500 to 3000 signs; more means that the place is wrong.
const _maxPageChars = 5000;
// The grader never gets more.
const _maxSpanChars = 150000;
// How many places are kept for each photo.
const _candidates = 5;

/// A stretch of the book, or why there is none.
class Span {
  /// Creates it.
  const new(this.text, this.reason, [this.scores = const []]);

  /// What the book says there; empty if it was not found.
  final String text;

  /// How it was found, or why it was not.
  final String reason;

  /// How sure each of its places is.
  final List<double> scores;

  /// Whether the grader can read it.
  bool get usable => text.isNotEmpty;
}

/// Finds it.
extension Anchors on BookHome {
  /// The stretch of the book [isbn] that [session] covers.
  Future<Span> findSpan(
    String isbn,
    Session session, {
    required Embed embed,
  }) async {
    final index = loadIndex(isbn);
    if (index == null) return const Span('', 'no book file attached');
    String cut(int start, int end) {
      final from = min(start, index.text.length);
      final to = min(min(end, index.text.length), from + _maxSpanChars);
      return to > from ? index.text.substring(from, to) : '';
    }

    final read = session.ebook;
    if (read != null) {
      return Span(cut(read.startOffset, read.endOffset), ebookReason);
    }
    final texts = [for (final photo in session.evidence) photo.text];
    if (texts.any((text) => pythonStrip(text).length < minAnchorChars)) {
      return const Span(
        '',
        'a photographed page had too little legible text to anchor',
      );
    }
    final found = index.search(await embed(texts), top: _candidates);
    final best = bestChain(found, max(1, session.pages) * _maxPageChars);
    if (best == null) {
      final top = [for (final hits in found) roundTo(hits.first.score, 3)];
      final shown = top.map(pythonFloat).join(', ');
      final tuple = top.length == 1 ? '($shown,)' : '($shown)';
      return Span('', 'no consistent anchors (top scores $tuple)', top);
    }
    return Span(cut(best.first.start, best.last.end), 'anchored', [
      for (final hit in best) roundTo(hit.score, 3),
    ]);
  }
}

/// The best choice of one place for each photo: all sure enough, in the order
/// of reading, and together no longer than [longest]. Null if there is none.
///
/// A photo whose first place is in the wrong chapter loses only that place.
List<Hit>? bestChain(List<List<Hit>> candidates, int longest) {
  List<Hit>? best;
  var most = double.negativeInfinity;
  void choose(List<Hit> chain) {
    if (chain.length == candidates.length) {
      if (chain.last.end - chain.first.start > longest) return;
      final sum = chain.fold<double>(0, (sum, hit) => sum + hit.score);
      if (sum > most) (best, most) = (chain, sum);
      return;
    }
    for (final hit in candidates[chain.length]) {
      if (hit.score < _minScore) continue;
      if (chain.isNotEmpty && chain.last.start > hit.start) continue;
      choose([...chain, hit]);
    }
  }

  if (candidates.isNotEmpty) choose(const []);
  return best;
}
