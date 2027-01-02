/// Takes the plain text out of a book file of any usual format.
///
/// A file with almost no text is refused: it is a scan without its text, a
/// comic or a locked book, and an empty index would make of every question "the
/// book says nothing of this".
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:book_guard_pc/src/index_job.dart';
import 'package:book_guard_pc/src/kindle.dart';
import 'package:book_guard_pc/src/stable_sort.dart';
import 'package:html/parser.dart' as markup;
import 'package:python_compat/python_compat.dart';

/// Far less than any real book has; a short novel has 150 000 signs.
const minBookChars = 20000;

const _patience = Duration(minutes: 10);
// A book that unpacks to more is a bomb, and not a book.
const int _maxUnpacked = 1 << 29;

/// What pandoc calls each format it reads.
const Map<String, String> pandocFormats = {
  '.epub': 'epub',
  '.kepub': 'epub',
  '.fb2': 'fb2',
  '.docx': 'docx',
  '.odt': 'odt',
  '.rtf': 'rtf',
};

const _plain = {'.txt', '.md', '.text'};
const _html = {'.html', '.htm', '.xhtml'};

/// Every format that can be read, by what reads it. The app lists the same
/// ones in `app/lib/src/book_formats.dart`.
const Map<String, Set<String>> formatGroups = {
  'ebook': {
    '.epub', '.kepub', '.fb2', '.docx', '.odt', '.rtf', //
    '.mobi', '.azw', '.azw3', '.fbz', '.htmlz', '.txtz',
  },
  'pdf': {'.pdf'},
  'djvu': {'.djvu', '.djv'},
  'text': {..._plain, ..._html},
};

final RegExp _code = RegExp(
  r'<(style|script)\b.*?</\1\s*>',
  dotAll: true,
  caseSensitive: false,
);
final _tag = RegExp('<[^>]+>');
final _blanks = RegExp(r'[ \t\r\f\v]+');
final RegExp _paragraphs = RegExp('\n[$pythonSpaceClass]*\n+');
final RegExp _entity = RegExp(
  '&(?:#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)',
);
// What a KF8 book has around each of its pages.
final RegExp _wraps = RegExp(
  r'<head\b.*?</head\s*>|<\?xml[^>]*>|<!DOCTYPE[^>]*>|</?(?:html|body)\b[^>]*>',
  dotAll: true,
  caseSensitive: false,
);

/// The ending of [name] in small letters, with its dot.
String suffixOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= name.lastIndexOf('/') + 1 || dot == name.length - 1
      ? ''
      : name.substring(dot).toLowerCase();
}

/// Whether a file with this [name] can be a book.
bool isBookFile(String name) =>
    formatGroups.values.any((group) => group.contains(suffixOf(name)));

/// [text] with one blank between words and an empty line between paragraphs.
String normalisedText(String text) => [
  for (final paragraph in text.split(_paragraphs))
    if (pythonStrip(paragraph).isNotEmpty)
      pythonStrip(
        pythonStrip(paragraph.replaceAll(_blanks, ' ')).split('\n').join(' '),
      ),
].join('\n\n');

/// The text of [html] that is seen: each tag becomes the end of a line.
String htmlText(String html) =>
    unescapedHtml(html.replaceAll(_code, '').replaceAll(_tag, '\n'));

/// [text] with the signs that its entities (`&amp;`) stand for.
String unescapedHtml(String text) {
  final known = <String, String>{};
  return text.replaceAllMapped(
    _entity,
    (match) => known[match[0]!] ??= markup.parseFragment(match[0]).text ?? '',
  );
}

/// The text of the book in [file]. Throws a [BookFileError].
Future<String> bookText(File file, {int least = minBookChars}) async {
  final suffix = suffixOf(file.path);
  if (!isBookFile(file.path)) {
    throw BookFileError(
      '${suffix.isEmpty ? 'no extension' : suffix} is not an ebook format '
      'book-guard reads',
    );
  }
  final raw = switch (suffix) {
    '.pdf' => await _pdf(file.path),
    '.djvu' || '.djv' => await _run('djvutxt', [file.path]),
    '.mobi' || '.azw' || '.azw3' => await _kindle(file),
    '.fbz' => await _inner(file),
    '.htmlz' || '.txtz' => _zipped(file, suffix),
    _ when _plain.contains(suffix) => _read(file),
    _ when _html.contains(suffix) => htmlText(_read(file)),
    _ => await _pandoc(file.path, pandocFormats[suffix]!),
  };
  final text = normalisedText(raw);
  final size = text.runes.length;
  if (size < least) {
    throw BookFileError(
      'only $size characters of text came out -- a scanned PDF without OCR, '
      'a comic, or a DRM-protected file cannot be checked against',
    );
  }
  return text;
}

// As Python reads a text file: each end of a line is one sign.
String _read(File file) => utf8
    .decode(file.readAsBytesSync(), allowMalformed: true)
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n');

Future<String> _pdf(String path) =>
    _run('pdftotext', ['-enc', 'UTF-8', path, '-']);

// In its sandbox: a book may not make pandoc read other files or the network.
Future<String> _pandoc(String path, String reader) => _run('pandoc', [
  '--sandbox',
  '-f',
  reader,
  '-t',
  'plain',
  '--wrap=none',
  path,
]);

Future<String> _run(String tool, List<String> arguments) async {
  final Process process;
  try {
    process = await Process.start(tool, arguments);
  } on ProcessException {
    throw BookFileError('$tool is not installed (install.sh installs it)');
  }
  await process.stdin.close().onError<Object>((_, _) {});
  const decoder = Utf8Decoder(allowMalformed: true);
  final out = process.stdout.transform(decoder).join();
  final err = process.stderr.transform(decoder).join();
  var late = false;
  final code = await process.exitCode.timeout(
    _patience,
    onTimeout: () {
      late = true;
      process.kill(ProcessSignal.sigkill);
      return process.exitCode;
    },
  );
  if (late) {
    throw BookFileError('$tool took longer than ${_patience.inSeconds}s');
  }
  final text = await out;
  final said = await err;
  if (code == 0) return text;
  final lines = pythonSplitLines(pythonStrip(said.isEmpty ? text : said));
  final last = lines.lastOrNull ?? 'no output';
  final short = last.length > 200 ? last.substring(0, 200) : last;
  throw BookFileError('$tool failed: $short (DRM-protected?)');
}

/// Runs [work] on a file [name] with [bytes] that is gone after it.
Future<String> _withFile(
  String name,
  List<int> bytes,
  Future<String> Function(String path) work,
) async {
  final folder = await Directory.systemTemp.createTemp('book-guard-');
  try {
    final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
    return await work(file.path);
  } finally {
    folder.deleteSync(recursive: true);
  }
}

Future<String> _kindle(File file) async {
  final KindleText book;
  try {
    book = readKindle(file.readAsBytesSync());
  } on KindleError catch (error) {
    throw BookFileError('mobi failed: $error (DRM-protected?)');
  }
  return switch (book) {
    KindlePdf(:final bytes) => await _withFile('book.pdf', bytes, _pdf),
    KindleHtml(:final html, isNew: false) => htmlText(html),
    KindleHtml(:final html) => await _withFile(
      'book.html',
      utf8.encode(html.replaceAll(_wraps, '\n')),
      (path) => _pandoc(path, 'html'),
    ),
  };
}

/// What is in the zip [file] with one of these [endings], by name.
List<(String, Uint8List)> _members(File file, Set<String> endings) {
  final suffix = suffixOf(file.path);
  final List<(String, Uint8List)> found;
  try {
    final files = stableSorted(
      ZipDecoder()
          .decodeBytes(file.readAsBytesSync(), verify: true)
          .files
          .where(
            (one) => one.isFile && endings.any(one.name.toLowerCase().endsWith),
          ),
      (a, b) => compareByCodePoint(a.name, b.name),
    );
    if (files.fold(0, (sum, one) => sum + one.size) > _maxUnpacked) {
      throw BookFileError(
        '$suffix unpacks to more than ${_maxUnpacked >> 20} MiB',
      );
    }
    found = [for (final one in files) (one.name, one.content)];
  } on FormatException {
    throw BookFileError(
      '$suffix is not a readable zip (File is not a zip file)',
    );
  }
  if (found.isEmpty) {
    throw BookFileError('$suffix has no ${endings.join('/')} file inside');
  }
  return found;
}

Future<String> _inner(File file) async {
  final (name, bytes) = _members(file, {'.fb2'}).first;
  return await _withFile(
    name.split('/').last,
    bytes,
    (path) => _pandoc(path, 'fb2'),
  );
}

String _zipped(File file, String suffix) {
  final isHtml = suffix == '.htmlz';
  final texts = [
    for (final (_, bytes) in _members(file, isHtml ? _html : {'.txt'}))
      utf8.decode(bytes, allowMalformed: true),
  ];
  return (isHtml ? texts.map(htmlText) : texts).join('\n\n');
}
