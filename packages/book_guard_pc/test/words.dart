/// The model of the tests; `steps_twin.py` has the same one.
library;

import 'dart:typed_data';

import 'package:book_guard_pc/src/embedder.dart';

/// A model whose vectors say which words a text has.
Future<List<Float32List>> wordVectors(List<String> texts) async => [
  for (final text in texts)
    unitOf(
      text.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).fold(
        Float32List(64),
        (vector, word) {
          final place = word.runes.fold(0, (sum, one) => sum + one) % 64;
          return vector..[place] += 1;
        },
      ),
    ),
];
