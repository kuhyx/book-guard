/// The JSON in the answer of a model.
library;

import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:python_compat/python_compat.dart';

/// A long text goes after this line, outside the JSON: prose is full of
/// quotation marks, and a small model often ends a string with one.
const textMarker = '---TEXT---';

/// What a second try adds to the prompt.
const retryNote =
    '\n\nIMPORTANT: your previous answer was not valid JSON. Answer with one '
    r'JSON object only, escaping every double quote inside strings as \".';

final _fence = RegExp(r'^```(?:json)?\s*|\s*```$');
final _commas = RegExp(r',+$');
final _spaceEnd = RegExp(r'\s+$');

/// The object in [answer], with what follows [textMarker] as its `text`.
/// Throws [ModelUnavailable] if [who] gave none.
Map<String, Object?> parseAnswer(String answer, String who) {
  final raw = pythonStrip(answer);
  final mark = raw.indexOf(textMarker);
  final head = mark < 0 ? raw : raw.substring(0, mark);
  // A small model puts a comma before the marker.
  final text = pythonStrip(head)
      .replaceAll(_fence, '')
      .replaceFirst(_commas, '')
      .replaceFirst(_spaceEnd, '');
  Never fail(String what) => throw ModelUnavailable(
    '$who answered with $what: ${pythonReprOf(cut(text, 200))}',
    malformed: true,
  );
  final Object? parsed;
  try {
    parsed = pythonJsonDecode(_escapeControls(text));
  } on FormatException {
    fail('non-JSON');
  }
  if (parsed is! Map<String, Object?>) fail('a non-object');
  if (mark < 0) return parsed;
  final body = raw.substring(mark + textMarker.length);
  return {...parsed, 'text': pythonStrip(body).replaceAll(_fence, '')};
}

// A model writes the line breaks of a long string as they are.
String _escapeControls(String text) {
  final out = StringBuffer();
  var inside = false;
  var escaped = false;
  for (final unit in text.codeUnits) {
    if (inside && !escaped && unit < 0x20) {
      out.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
      continue;
    }
    if (unit == 0x22 && !escaped) inside = !inside;
    escaped = unit == 0x5c && !escaped;
    out.writeCharCode(unit);
  }
  return '$out';
}
