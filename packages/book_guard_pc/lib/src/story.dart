/// Where the story of a book starts and ends in its text.
library;

import 'package:python_compat/python_compat.dart';

// The story starts at the first paragraph this long: what comes before it is
// short.
const _longParagraph = 200;
// The notes of the publisher are looked for in the last tenth.
const _lastShare = 0.1;
// Wikisource puts this before each note.
const _footnote = '↑';

final _theEnd = RegExp(
  '^(?:THE END|The End|END|KONIEC|Koniec|FIN|Fin)[^$pythonWordClass]*\$',
  unicode: true,
);

/// The start and the end of the story in [text], without what the publisher
/// put before and after it.
///
/// The end is the last paragraph before a "THE END" or a list of notes in the
/// last tenth of the text.
(int, int) storyBounds(String text) {
  final paragraphs = _paragraphsOf(text);
  final start = paragraphs
      .where((one) => one.$2 - one.$1 >= _longParagraph)
      .map((one) => one.$1)
      .firstOrNull;
  final tail = text.length * (1 - _lastShare);
  final marker = paragraphs
      .where(
        (one) =>
            one.$1 >= tail &&
            (text[one.$1] == _footnote ||
                _theEnd.hasMatch(pythonStrip(text.substring(one.$1, one.$2)))),
      )
      .map((one) => one.$1)
      .firstOrNull;
  final ends = paragraphs
      .map((one) => one.$2)
      .where((end) => marker == null || end <= marker);
  return (start ?? 0, ends.lastOrNull ?? 0);
}

/// The lines that stand together, without an empty one between them.
List<(int, int)> _paragraphsOf(String text) {
  final found = <(int, int)>[];
  int? start;
  var end = 0;
  var at = 0;
  for (final line in text.split('\n')) {
    if (pythonStrip(line).isEmpty) {
      if (start != null) found.add((start, end));
      start = null;
    } else {
      start ??= at;
      end = at + line.length;
    }
    at += line.length + 1;
  }
  if (start != null) found.add((start, end));
  return found;
}
