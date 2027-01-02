/// The page map of each book, as the PC keeps it for itself.
///
/// The phone can write on the share, so a read is counted with this copy and
/// never with the one that the app gets.
library;

import 'dart:io';

import 'package:book_guard/ebook.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:python_compat/python_compat.dart';

/// A page map, and what it was made of.
typedef StoredMap = ({EbookMap map, String generatedAt, String inputs});

/// The maps on disk.
extension EbookMaps on BookHome {
  /// Where the map of [isbn] is.
  File ebookMap(String isbn) => File('$ebookMaps/$isbn.json');

  /// The map of [isbn]; null without one, or if it cannot be read.
  StoredMap? loadMap(String isbn) {
    final file = ebookMap(isbn);
    if (!file.existsSync()) return null;
    try {
      final raw = pythonJsonDecodeBytes(file.readAsBytesSync());
      if (raw case {
        'text_sha': final String _,
        'chars': final int _,
        'generated_at': final String generatedAt,
        'inputs': final String inputs,
      }) {
        final map = EbookMap.fromJson(raw);
        if (map != null) {
          return (map: map, generatedAt: generatedAt, inputs: inputs);
        }
      }
      warn('no page map in ${file.path}: no reading in the app');
    } on Exception catch (error) {
      warn('unreadable page map ${file.path} ($error): no reading in the app');
    }
    return null;
  }

  /// What the state tells the app about the book [isbn]; null without a map.
  Map<String, Object?>? ebookInfo(String isbn) {
    final found = loadMap(isbn);
    if (found == null) return null;
    return {
      'map': 'ebooks/$isbn.map.json',
      'text': 'ebooks/$isbn.txt',
      'text_sha': found.map.textSha,
      'chars': found.map.chars,
      'photos': found.map.photos,
      'generated_at': found.generatedAt,
    };
  }
}
