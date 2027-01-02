/// What Claude may ask about the reading. Nothing here writes, grades or
/// unlocks, and no answer holds the key or a login.
library;

import 'dart:math';

import 'package:book_guard_pc/src/anchor.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/rounding.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:python_compat/python_compat.dart';

const _mostPassages = 10;

/// The answers, each a JSON object.
class BookTools {
  /// Creates it.
  const new(this.home, {required this.pools, required this.embed});

  /// The files.
  final BookHome home;

  /// The free and sick days.
  final DayPools pools;

  /// Makes the vectors of texts.
  final Embed embed;

  /// What the app reads too, made now.
  Future<Map<String, Object?>> status() async =>
      home.stateJson(await home.snapshot(pools));

  /// The passages of the current book that are most like [query].
  Future<Map<String, Object?>> search(String query, {int top = 5}) async {
    final book = home.ledger.load().books.lastOrNull;
    final index = book == null ? null : home.loadIndex(book.isbn);
    if (book == null || index == null) {
      return {'error': 'no book file attached (book-guard attach FILE)'};
    }
    final hits = index.search(
      await embed([query]),
      top: top.clamp(1, _mostPassages),
    );
    return {
      'book': book.label,
      'passages': [
        for (final hit in hits.first)
          {
            'score': roundTo(hit.score, 3),
            'offset': hit.start,
            'text': index.text.substring(
              hit.start,
              min(hit.end, index.text.length),
            ),
          },
      ],
    };
  }

  /// The text of the book between the two photos of the session [id].
  Future<Map<String, Object?>> sessionText(String id) async {
    final view = [
      for (final one in (await home.snapshot(pools)).sessions)
        if (one.session.id == id) one,
    ].firstOrNull;
    if (view == null) return {'error': 'no session ${pythonReprOf(id)}'};
    final span = await home.findSpan(
      view.book?.isbn ?? '',
      view.session,
      embed: embed,
    );
    return {'reason': span.reason, 'scores': span.scores, 'text': span.text};
  }
}
