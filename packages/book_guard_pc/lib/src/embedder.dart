/// Turns texts into vectors: texts that mean the same lie close together.
///
/// The model knows many languages on purpose: the photographed pages may be a
/// Polish translation of the English file, or the reverse.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/onnx.dart';
import 'package:book_guard_pc/src/tokens.dart';
import 'package:crypto/crypto.dart';

/// The name of the model; it is in every index.
const embedModel =
    'sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2';

/// How many texts go through the model at once. Hundreds at a time took
/// 7.6 GiB and the kernel ended the run.
const embedBatch = 16;

typedef _Stored = ({String name, String sha});

const _repository = 'Qdrant/paraphrase-multilingual-MiniLM-L12-v2-onnx-Q';
const _revision = 'faf4aa4225822f3bc6376869cb1164e8e3feedd0';
const _Stored _network = (
  name: 'model_optimized.onnx',
  sha: '634d0f66c29dc934c8fa72b8a4fe91dd4d420a22f1d82a241058d4316e659a99',
);
const _Stored _vocabulary = (
  name: 'tokenizer.json',
  sha: 'fa685fc160bbdbab64058d4fc91b60e62d207e8dc60b9af5c002c5ab946ded00',
);
const _padding = 1;

/// The model cannot be used here now: it says nothing about the book.
class EmbedderError implements Exception {
  /// Creates it.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// Gives a vector of length 1 for each text.
typedef Embed = Future<List<Float32List>> Function(List<String> texts);

/// The real one, of [home]. The model is loaded at the first text, and kept.
Embed embedWith(BookHome home) {
  _Embedder? loaded;
  return (texts) async {
    if (texts.isEmpty) return const [];
    try {
      final embedder = loaded ??= await _Embedder.load(home);
      return embedder.embed(texts);
    } on OnnxError catch (error) {
      throw EmbedderError('$error');
    }
  };
}

/// [vector] made 1 long, so that a product of two is their likeness.
Float32List unitOf(Float32List vector) {
  var sum = 0.0;
  for (final one in vector) {
    sum += one * one;
  }
  final length = max(sqrt(sum), 1e-9);
  return Float32List.fromList([for (final one in vector) one / length]);
}

class _Embedder {
  const new(this._tokens, this._model);

  static Future<_Embedder> load(BookHome home) async {
    final words = await _fileOf(home, _vocabulary);
    final model = await _fileOf(home, _network);
    return _Embedder(
      Tokens.parse(words.readAsStringSync()),
      OnnxModel.open(model.path),
    );
  }

  final Tokens _tokens;
  final OnnxModel _model;

  List<Float32List> embed(List<String> texts) => [
    for (var at = 0; at < texts.length; at += embedBatch)
      ..._batch(texts.sublist(at, min(at + embedBatch, texts.length))),
  ];

  /// The mean of the vectors of all pieces of a text is the one of the text.
  List<Float32List> _batch(List<String> texts) {
    final rows = [for (final text in texts) _tokens.encode(text)];
    final width = rows.fold(0, (most, row) => max(most, row.length));
    final size = rows.length * width;
    final ids = Int64List(size)..fillRange(0, size, _padding);
    final mask = Int64List(size);
    for (final (at, row) in rows.indexed) {
      ids.setAll(at * width, row);
      mask.fillRange(at * width, at * width + row.length, 1);
    }
    final out = _model.run(
      [
        for (final name in _model.inputs)
          switch (name) {
            'input_ids' => ids,
            'attention_mask' => mask,
            _ => Int64List(size),
          },
      ],
      [rows.length, width],
    );
    final depth = out.shape.last;
    return [
      for (final (at, row) in rows.indexed)
        unitOf(_mean(out.values, at * width * depth, row.length, depth)),
    ];
  }
}

Float32List _mean(Float32List values, int from, int count, int depth) {
  final sum = Float64List(depth);
  for (var piece = 0; piece < count; piece++) {
    final start = from + piece * depth;
    for (var at = 0; at < depth; at++) {
      sum[at] += values[start + at];
    }
  }
  return Float32List.fromList([for (final one in sum) one / count]);
}

/// The [file] of the model: as fastembed stored it, or fetched once.
Future<File> _fileOf(BookHome home, _Stored file) async {
  final root = '${home.data}/models';
  final stored = '$root/models--${_repository.replaceAll('/', '--')}/snapshots';
  final old = File('$stored/$_revision/${file.name}');
  if (old.existsSync()) return old;
  final fetched = File('$root/$_revision/${file.name}');
  if (fetched.existsSync()) return fetched;
  final url = Uri.https(
    'huggingface.co',
    '/$_repository/resolve/$_revision/${file.name}',
  );
  final part = File('${fetched.path}.part');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    fetched.parent.createSync(recursive: true);
    final answer = await (await client.getUrl(url)).close();
    if (answer.statusCode != HttpStatus.ok) {
      throw EmbedderError('no ${file.name}: ${answer.statusCode} of $url');
    }
    await answer.pipe(part.openWrite());
    final sha = await sha256.bind(part.openRead()).first;
    if ('$sha' != file.sha) {
      throw EmbedderError('${file.name} from $url is another file: $sha');
    }
    return part.renameSync(fetched.path);
  } on IOException catch (error) {
    throw EmbedderError('no ${file.name}: $error');
  } finally {
    client.close(force: true);
    if (part.existsSync()) part.deleteSync();
  }
}
