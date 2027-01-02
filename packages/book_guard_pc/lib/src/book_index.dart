/// The search index of a book: parts of its text, each with a vector.
///
/// One SQLite file for each ISBN. The whole text is in it too, so a stretch of
/// the book can be read from one place to another, without holes.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/sqlite.dart';
import 'package:book_guard_pc/src/stable_sort.dart';
import 'package:crypto/crypto.dart';

/// How long a part is.
///
/// The parts are smaller than a page and overlap by half. Parts as long as a
/// page lost on 2026-09-26: one English page was found 200 000 signs away.
const chunkChars = 700;

/// How far apart two parts begin.
const strideChars = 350;

/// How many parts are written at once: about 10 s of work.
const checkpointChunks = 64;

final _astral = RegExp(r'[\u{10000}-\u{10ffff}]', unicode: true);

/// A part that was found: where it is, and how like the question it is.
typedef Hit = ({int start, int end, double score});

/// Told how many parts of how many are ready.
typedef IndexProgress = void Function(int done, int total);

/// [text] as the app gets it: a sign that takes two units becomes U+FFFD.
///
/// So a place in it is the same number here and in Python.
String servedText(String text) => text.replaceAll(_astral, '\u{fffd}');

/// Where the parts of a text of [length] signs start and end.
List<(int, int)> windowsOf(int length) {
  final parts = <(int, int)>[];
  for (var start = 0; start < length; start += strideChars) {
    final end = min(length, start + chunkChars);
    parts.add((start, end));
    if (end == length) break;
  }
  return parts;
}

/// An index that was read.
class BookIndex {
  /// Creates it.
  const new({
    required this.text,
    required this.source,
    required this.offsets,
    required this.vectors,
  });

  /// The whole book, as [servedText].
  final String text;

  /// The name of the file it was made from.
  final String source;

  /// Where each part starts and ends.
  final List<(int, int)> offsets;

  /// The vector of each part.
  final List<Float32List> vectors;

  /// The [top] best parts for each of [questions].
  List<List<Hit>> search(List<Float32List> questions, {int top = 1}) => [
    for (final question in questions) _best(unitOf(question), top),
  ];

  /// How like [question], a vector of length 1, each part is.
  List<double> likeness(Float32List question) => [
    for (final vector in vectors) _product(question, vector),
  ];

  List<Hit> _best(Float32List question, int top) {
    final scores = likeness(question);
    final hits = <Hit>[
      for (final (at, (start, end)) in offsets.indexed)
        (start: start, end: end, score: scores[at]),
    ];
    return stableSorted(
      hits,
      (a, b) => b.score.compareTo(a.score),
    ).take(top).toList();
  }
}

double _product(Float32List one, Float32List other) {
  var sum = 0.0;
  for (var at = 0; at < one.length; at++) {
    sum += one[at] * other[at];
  }
  return sum;
}

/// Reads and makes the indexes.
extension BookIndexes on BookHome {
  /// Where the index of [isbn] is.
  File indexFile(String isbn) => File('$data/books/$isbn.sqlite');

  /// The index of [isbn]; null if the book has no file.
  BookIndex? loadIndex(String isbn) {
    final file = indexFile(isbn);
    if (isbn.isEmpty || !file.existsSync()) return null;
    final db = Sqlite.open(file.path);
    try {
      final meta = {
        for (final [name, value] in db.run('SELECT key, value FROM meta'))
          name: value,
      };
      final rows = db.run(
        'SELECT start, end, vector FROM chunks ORDER BY start',
      );
      return BookIndex(
        text: servedText(meta['text']! as String),
        source: meta['source'] as String? ?? '',
        offsets: [
          for (final [start, end, _] in rows) (start! as int, end! as int),
        ],
        vectors: [
          for (final [_, _, vector] in rows)
            (vector! as Uint8List).buffer.asFloat32List(),
        ],
      );
    } finally {
      db.close();
    }
  }

  /// Makes the index of [isbn] from [text], and gives the number of parts.
  ///
  /// A run that is killed goes on where it stopped: the parts are written into
  /// `<isbn>.partial`, [checkpointChunks] at a time, and only a whole one takes
  /// the place of the index. Its digest proves that it is of the same text and
  /// the same model.
  Future<int> buildIndex(
    String isbn,
    String text, {
    required String source,
    required Embed embed,
    IndexProgress? progress,
  }) async {
    final served = servedText(text);
    final parts = windowsOf(served.length);
    // The model reads the text as it is, as in Python; only places are served.
    final signs = served.length == text.length ? null : text.runes.toList();
    final target = indexFile(isbn)..parent.createSync(recursive: true);
    final partial = File('$data/books/$isbn.partial');
    final db = _openPartial(partial);
    try {
      var done = _resume(db, text, source);
      progress?.call(done, parts.length);
      while (done < parts.length) {
        final some = parts.skip(done).take(checkpointChunks).toList();
        final vectors = await embed([
          for (final (start, end) in some)
            if (signs == null)
              text.substring(start, end)
            else
              String.fromCharCodes(signs, start, end),
        ]);
        db.atOnce(() {
          for (final (at, (start, end)) in some.indexed) {
            db.run('INSERT INTO chunks VALUES (?, ?, ?)', [
              start,
              end,
              Uint8List.sublistView(vectors[at]),
            ]);
          }
        });
        done += some.length;
        progress?.call(done, parts.length);
      }
    } finally {
      db.close();
    }
    partial.renameSync(target.path);
    return parts.length;
  }

  /// A file that SQLite cannot read is begun again.
  Sqlite _openPartial(File partial) {
    final db = Sqlite.open(partial.path);
    try {
      db.run('PRAGMA schema_version');
      return db;
    } on SqliteError catch (error) {
      db.close();
      warn('unreadable ${partial.path} ($error); starting it over');
      partial.deleteSync();
      return Sqlite.open(partial.path);
    }
  }
}

/// How many parts of [text] are in [db] already; one of another text is
/// emptied.
int _resume(Sqlite db, String text, String source) {
  db
    ..run('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)')
    ..run(
      'CREATE TABLE IF NOT EXISTS chunks (start INT, end INT, vector BLOB)',
    );
  final digest = '${sha256.convert(utf8.encode('$embedModel\n$text'))}';
  final known = db.run("SELECT value FROM meta WHERE key = 'digest'");
  if (known case [[final String old]] when old == digest) {
    return db.run('SELECT COUNT(*) FROM chunks').single.single! as int;
  }
  db.atOnce(() {
    db
      ..run('DELETE FROM meta')
      ..run('DELETE FROM chunks');
    for (final MapEntry(:key, :value) in {
      'text': text,
      'source': source,
      'model': embedModel,
      'digest': digest,
    }.entries) {
      db.run('INSERT INTO meta VALUES (?, ?)', [key, value]);
    }
  });
  return 0;
}
