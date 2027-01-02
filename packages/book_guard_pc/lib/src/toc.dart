/// The chapters on a photo of the contents.
///
/// The app sends such a photo as `toc-*.jpg`, from a button of its own. A model
/// copies the lines, as Tesseract leaves whole entries out without a word.
library;

import 'dart:convert';

import 'package:book_guard_pc/src/books.dart';

/// How the name of such a photo begins.
const tocPrefix = 'toc-';

/// What the model is.
const tocSystem = 'You transcribe tables of contents of printed books.';

/// What it is asked.
const tocPrompt = '''
This photo shows a book's table of contents. Answer with
the line {"kind": "toc"}, then a line containing only ---TEXT---, then one
line per entry exactly as printed: the title, a space, the page number.
Copy titles verbatim; skip entries without a page number.
''';

final _leader = RegExp(r'\s*[.·…_]{3,}|\s*(?:\. ){3,}');
final _line = RegExp(
  r'^\s*(.*?\p{L}.*?)[\s.·…_\-–—]*?(\d{1,4})\s*$',
  unicode: true,
);
final _edges = RegExp(r'^[ .·…_\-–—\t]+|[ .·…_\-–—\t]+$');
final _letter = RegExp(r'\p{L}', unicode: true);

/// Each line of [text] that ends in a page number.
List<Chapter> chaptersOf(String text) => normaliseChapters([
  for (final line in LineSplitter.split(text))
    if (_line.firstMatch(line) case final match?)
      if (match[1]!.split(_leader).first.replaceAll(_edges, '') case final title
          when _letter.allMatches(title).length >= 3)
        [int.parse(match[2]!), title],
]);
