/// Cuts a text into the pieces that the embedding model knows.
///
/// What `tokenizer.json` of the model asks for, and no more: the character map
/// of SentencePiece, words at white space, and the likeliest cut of each word.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:python_compat/python_compat.dart';

const _start = 0;
const _end = 2;
const _unknown = 3;
const _mark = '\u2581';
// What the library of Hugging Face takes off for a sign that is not known.
const _unknownPenalty = 10.0;
// A longer cluster is never in the map as a whole.
const _clusterBytes = 6;

final RegExp _spaces = RegExp('[$pythonSpaceClass]+');

/// The tokenizer of one model.
class Tokens {
  /// Reads the text of `tokenizer.json`.
  factory parse(String text) {
    if (jsonDecode(text) case {
      'normalizer': {'precompiled_charsmap': final String map},
      'truncation': {'max_length': final int limit},
      'model': {'type': 'Unigram', 'vocab': final List<Object?> words},
    }) {
      final scores = Float64List(words.length);
      final ids = <String, int>{};
      for (final (id, word) in words.indexed) {
        final [name as String, score as num] = word! as List<Object?>;
        scores[id] = score.toDouble();
        ids[name] = id;
      }
      return Tokens._(_CharMap(base64.decode(map)), ids, scores, limit);
    }
    throw const FormatException('not a tokenizer that book-guard knows');
  }

  new _(this._map, this._ids, this._scores, this._limit)
    : _longest = _ids.keys.fold(0, (most, word) {
        final size = word.length;
        return size > most ? size : most;
      }),
      _unknownScore =
          _scores.reduce((least, one) => one < least ? one : least) -
          _unknownPenalty;

  final _CharMap _map;
  final Map<String, int> _ids;
  final Float64List _scores;
  final int _limit;
  final int _longest;
  final double _unknownScore;

  /// The numbers of the pieces of [text], with a start and an end around them.
  /// What is over the limit of the model is cut off.
  List<int> encode(String text) {
    final room = _limit - 2;
    final pieces = <int>[];
    for (final word in _map.normalise(text).split(_spaces)) {
      if (word.isEmpty) continue;
      // A mark inside a word begins a piece of its own.
      for (final part in '$_mark$word'.split(_mark).skip(1)) {
        pieces.addAll(_cut('$_mark$part'));
      }
      if (pieces.length >= room) break;
    }
    return [_start, ...pieces.take(room), _end];
  }

  /// The cut of [word] whose pieces are the likeliest together.
  List<int> _cut(String word) {
    final size = word.length;
    final best = List<({double score, int from, int id})?>.filled(
      size + 1,
      null,
    );
    void offer(int from, int to, int id, double score) {
      final sum = score + (best[from]?.score ?? 0);
      final old = best[to];
      if (old == null || sum > old.score) {
        best[to] = (score: sum, from: from, id: id);
      }
    }

    for (var from = 0; from < size;) {
      final sign = (word.codeUnitAt(from) & 0xfc00) == 0xd800 ? 2 : 1;
      var alone = false;
      for (var to = from + sign; to <= size && to - from <= _longest; to++) {
        final id = _ids[word.substring(from, to)];
        if (id == null) continue;
        offer(from, to, id, _scores[id]);
        alone = alone || to == from + sign;
      }
      if (!alone) offer(from, from + sign, _unknown, _unknownScore);
      from += sign;
    }
    final pieces = <int>[];
    for (var at = size; at > 0; at = best[at]!.from) {
      final id = best[at]!.id;
      // Unknown signs side by side are one piece.
      if (id == _unknown && pieces.lastOrNull == _unknown) continue;
      pieces.add(id);
    }
    return pieces.reversed.toList();
  }
}

/// The character map of SentencePiece: a trie of UTF-8 bytes in an array, and
/// after it the texts that its leaves point to, each with a zero at its end.
class _CharMap {
  new(Uint8List bytes)
    : this._(bytes, ByteData.sublistView(bytes).getUint32(0, Endian.little));

  new _(Uint8List bytes, int size)
    : _trie = [
        for (var at = 4; at < 4 + size; at += 4)
          ByteData.sublistView(bytes).getUint32(at, Endian.little),
      ],
      _texts = Uint8List.sublistView(bytes, 4 + size);

  final List<int> _trie;
  final Uint8List _texts;

  /// [text] with each sign as the model knows it.
  String normalise(String text) {
    final out = StringBuffer();
    for (final cluster in text.characters) {
      // Plain letters, the most of a book, stay as they are.
      if (cluster.length == 1 && _isPlain(cluster.codeUnitAt(0))) {
        out.write(cluster);
        continue;
      }
      final whole = utf8.encode(cluster).length < _clusterBytes
          ? _textOf(cluster)
          : null;
      if (whole != null) {
        out.write(whole);
        continue;
      }
      for (final rune in cluster.runes) {
        final sign = String.fromCharCode(rune);
        out.write(_textOf(sign) ?? sign);
      }
    }
    return out.toString();
  }

  /// What the shortest beginning of [signs] in the map stands for.
  String? _textOf(String signs) {
    int next(int unit) => (unit >> 10) << ((unit & (1 << 9)) >> 6);
    var at = next(_trie[0]);
    for (final byte in utf8.encode(signs)) {
      if (byte == 0) return null;
      at ^= byte;
      final unit = _trie[at];
      if (unit & 0x800000ff != byte) return null;
      at ^= next(unit);
      if ((unit >> 8) & 1 == 0) continue;
      final from = _trie[at] & 0x7fffffff;
      return utf8.decode(_texts.sublist(from, _texts.indexOf(0, from)));
    }
    return null;
  }
}

bool _isPlain(int sign) => sign > 0x20 && sign < 0x7f;
