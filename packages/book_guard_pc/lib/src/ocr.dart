/// Reads a photo with no model: a barcode with zbar, print with Tesseract.
///
/// Which way is up comes from the page, as a phone over a book cannot tell.
/// Tesseract's own guess decides; when it is not sure, the turn with the most
/// words that were read for certain wins. A tool that is not there reads
/// nothing.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/src/gray_page.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:gatelock/gatelock.dart';
import 'package:image/image.dart' as img;
import 'package:python_compat/python_compat.dart';

const _patience = Duration(seconds: 120);
const _textLimit = 1500;

const _osdEdge = 1600;
const _scoreEdge = 1000;
// At the 4032 pixels of the camera Tesseract missed what it reads at 2000.
const _scanEdge = 2000;

// Measured: 16.3 on a photo that lay on its side, 0.0 on a dim one.
const _osdTrust = 5.0;
const _sureConfidence = 80.0;
const _sureLength = 3;
const _wide = 1.5;

final _letters = RegExp(r'^[\p{L}]+$', unicode: true);
final _hyphen = RegExp(r'([\p{L}\p{N}_])-\n([\p{L}\p{N}_])', unicode: true);
final _isbnNoise = RegExp('[^0-9Xx]');

/// A word as Tesseract read it.
typedef Word = ({
  String text,
  double confidence,
  int wide,
  int high,
  String line,
});

/// The text of a page, and the turn that makes it upright.
typedef PageText = ({String text, int rotation});

/// Reads the text of a photo.
typedef PageReader = Future<PageText> Function(img.Image photo);

/// Finds the barcode on a photo.
typedef BarcodeReader = Future<String?> Function(File photo);

/// The digits of an ISBN, with a last X; null if [raw] cannot be one.
String? normaliseIsbn(Object? raw) {
  final text = '${raw ?? ''}'.replaceAll(_isbnNoise, '').toUpperCase();
  return text.length == 10 || text.length == 13 ? text : null;
}

/// The words in the `tsv` output of Tesseract.
List<Word> wordsOf(String tsv) => [
  for (final row in LineSplitter.split(tsv).skip(1))
    if (row.split('\t') case final cells when cells.length == 12)
      if (pythonStrip(cells[11]) case final text when text.isNotEmpty)
        if ((
              double.tryParse(cells[10]),
              int.tryParse(cells[8]),
              int.tryParse(cells[9]),
            )
            case (final confidence?, final wide?, final high?))
          (
            text: text,
            confidence: confidence,
            wide: wide,
            high: high,
            line: cells.sublist(2, 5).join('.'),
          ),
];

/// The [words] as printed lines, without the hyphens at their ends; not more
/// than the grader takes.
String pageText(List<Word> words) {
  final lines = <String, List<String>>{};
  for (final word in words) {
    lines.putIfAbsent(word.line, () => []).add(word.text);
  }
  final raw = lines.values.map((line) => line.join(' ')).join('\n');
  return cut(
    raw.replaceAllMapped(_hyphen, (match) => '${match[1]}${match[2]}'),
    _textLimit,
  );
}

/// The reader with the tools of this PC.
class Ocr {
  /// Creates it.
  const new({this.warn = warnOnStderr});

  /// Where a warning goes.
  final GateLog warn;

  /// The text on [photo], and how it has to be turned.
  Future<PageText> read(img.Image photo) async {
    final gray = GrayPage.of(photo);
    final rotation = await uprightTurn(gray);
    final page = gray.turned(rotation).shrunk(_scanEdge).flattened();
    return (text: pageText(await _words(page)), rotation: rotation);
  }

  /// The degrees counter-clockwise that make the text of [gray] upright.
  Future<int> uprightTurn(GrayPage gray) async {
    final small = gray.shrunk(_osdEdge);
    final said = await _tesseract(small, const ['--psm', '0']);
    final turn = RegExp(r'Rotate: (\d+)').firstMatch(said);
    final trust = RegExp(r'Orientation confidence: ([\d.]+)').firstMatch(said);
    if (turn != null &&
        trust != null &&
        (double.tryParse(trust[1]!) ?? 0) >= _osdTrust) {
      return (360 - int.parse(turn[1]!)) % 360;
    }
    final scores = <int, int>{
      for (final angle in const [0, 90, 180, 270])
        angle: await _sureWords(small.turned(angle)),
    };
    final best = scores.values.reduce(max);
    return scores.keys.firstWhere((angle) => scores[angle] == best);
  }

  // The words read for certain that lie flat. Those of a page on its side are
  // read nearly as well, but their boxes are higher than wide.
  Future<int> _sureWords(GrayPage page) async => [
    for (final word in await _words(page.flattened().shrunk(_scoreEdge)))
      if (word.confidence >= _sureConfidence &&
          word.text.runes.length >= _sureLength &&
          _letters.hasMatch(word.text) &&
          word.wide > _wide * word.high)
        word,
  ].length;

  Future<List<Word>> _words(GrayPage page) async =>
      wordsOf(await _tesseract(page, const ['-l', 'pol', '--psm', '3', 'tsv']));

  Future<String> _tesseract(GrayPage page, List<String> arguments) =>
      _run('tesseract', ['stdin', '-', ...arguments], page.toPgm());

  /// The ISBN of the barcode on [photo], if there is one.
  Future<String?> barcode(File photo) async {
    final out = await _run('zbarimg', [
      '--quiet',
      '--raw',
      '-Sdisable',
      '-Sean13.enable',
      photo.path,
    ]);
    for (final line in LineSplitter.split(out)) {
      final isbn = normaliseIsbn(line);
      if (isbn != null &&
          isbn.length == 13 &&
          (isbn.startsWith('978') || isbn.startsWith('979'))) {
        return isbn;
      }
    }
    return null;
  }

  // What the tool printed; nothing if it is not there, failed or hung.
  Future<String> _run(
    String tool,
    List<String> arguments, [
    List<int> input = const [],
  ]) async {
    try {
      final process = await Process.start(tool, arguments);
      final out = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final err = process.stderr.drain<void>();
      process.stdin.add(input);
      // A tool that ends early closes its input; that is no failure here.
      await process.stdin.close().onError<Object>((_, _) {});
      await process.exitCode.timeout(
        _patience,
        onTimeout: () {
          warn('$tool took too long');
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      await err;
      return await out;
    } on ProcessException catch (error) {
      warn('$tool failed ($error)');
      return '';
    }
  }
}
