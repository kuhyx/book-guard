/// Cuts the pictures out of a PDF for the reader in the app.
///
/// Each is cut from its page as it is drawn, and not taken out of the file:
/// that keeps its mask, its colours and the words over it. It takes seconds, so
/// only the index run does it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_files.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/picture_places.dart';
import 'package:book_guard_pc/src/rounding.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:python_compat/python_compat.dart';

// Goes up when the pictures of the books that have them must be cut again.
const _version = 1;
const _dotsPerInch = 150;
const _pointsPerInch = 72;
const _patience = Duration(minutes: 5);

/// A tool of poppler failed.
class _ToolError implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef _Source = ({String isbn, File pdf, String textSha, String madeFrom});

/// Cuts them.
extension EbookPictures on BookHome {
  File _listFile(String isbn) => File('$ebooks/$isbn.images.json');

  /// The list as it was written last; empty without one that can be read.
  Map<String, Object?> _listed(String isbn) {
    final file = _listFile(isbn);
    if (!file.existsSync()) return const {};
    try {
      return switch (pythonJsonDecodeBytes(file.readAsBytesSync())) {
        final Map<String, Object?> list => list,
        _ => const {},
      };
    } on Exception catch (error) {
      warn('unreadable ${file.path} ($error): cut again');
      return const {};
    }
  }

  /// The book being read, if it has a page map and a PDF.
  _Source? _source() {
    final isbn = ledger.load().books.lastOrNull?.isbn;
    final found = isbn == null ? null : loadMap(isbn);
    if (isbn == null || found == null) return null;
    final pdf = File('$data/books/$isbn.pdf');
    if (!pdf.existsSync()) return null;
    final (size, changed) = stampOf(pdf);
    final textSha = found.map.textSha;
    return (
      isbn: isbn,
      pdf: pdf,
      textSha: textSha,
      madeFrom: '$_version:$size:$changed:$textSha',
    );
  }

  /// Whether the pictures were never cut from this PDF for this text.
  ///
  /// A try that failed counts as done here: only the next index run does it
  /// again, and not each photo.
  bool get picturesWait => switch (_source()) {
    null => false,
    final source => _listed(source.isbn)['from'] != source.madeFrom,
  };

  /// Cuts the pictures of the book being read, and says whether it wrote a
  /// list.
  Future<bool> servePictures() async {
    final source = _source();
    if (source == null) return false;
    final _Source(:isbn, :pdf, :textSha, :madeFrom) = source;
    final old = _listed(isbn);
    if (old['from'] == madeFrom && !pythonTruthOf(old['failed'])) return false;
    final text = loadIndex(isbn)?.text ?? '';
    var entries = const <Map<String, Object?>>[];
    var failed = '';
    if (shaOfText(text) != textSha) {
      // A new file whose pages are not found yet: the app reads the old one.
      failed = 'the page map is of another text';
    } else {
      try {
        entries = await _cut(pdf, await _found(pdf, text), isbn);
      } on IOException catch (error) {
        failed = '$error';
      } on _ToolError catch (error) {
        failed = '$error';
      }
    }
    if (failed.isNotEmpty) warn('$isbn: no pictures in the app: $failed');
    writeJson(_listFile(isbn), {
      'schema': 1,
      'from': madeFrom,
      'text_sha': textSha,
      'failed': failed,
      'images': entries,
    }, indent: 1);
    return true;
  }

  Future<List<Map<String, Object?>>> _cut(
    File pdf,
    List<Picture> pictures,
    String isbn,
  ) async {
    final entries = <Map<String, Object?>>[];
    for (final (:page, :place, :at) in pictures) {
      final bytes = await _pictureOf(pdf, page + 1, place);
      final size = img.JpegDecoder().startDecode(bytes);
      if (size == null) throw _ToolError('no picture on page ${page + 1}');
      final name = '${'${sha256.convert(bytes)}'.substring(0, 16)}.jpg';
      File('$ebooks/$isbn/$name')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      entries.add({
        'at': at,
        'file': 'ebooks/$isbn/$name',
        'width': size.width,
        'height': size.height,
      });
    }
    return entries;
  }
}

Future<List<Picture>> _found(File pdf, String text) async {
  final folder = await Directory.systemTemp.createTemp('book_guard-');
  final String xml;
  try {
    final stem = '${folder.path}/book';
    await _run('pdftohtml', ['-xml', '-q', '-zoom', '1', pdf.path, stem]);
    final bytes = File('$stem.xml').readAsBytesSync();
    xml = utf8.decode(bytes, allowMalformed: true);
  } finally {
    folder.deleteSync(recursive: true);
  }
  final raw = await _run('pdftotext', ['-enc', 'UTF-8', pdf.path, '-']);
  return picturesOf(
    servedText(xml),
    servedText(utf8.decode(raw, allowMalformed: true)),
    text,
  );
}

Future<Uint8List> _pictureOf(File pdf, int page, Rectangle<int> place) {
  int dots(int points) => roundHalfEven(points * _dotsPerInch / _pointsPerInch);
  final (left, top) = (dots(place.left), dots(place.top));
  return _run('pdftoppm', [
    ...['-r', '$_dotsPerInch', '-f', '$page', '-l', '$page', '-singlefile'],
    ...['-x', '$left', '-y', '$top'],
    ...['-W', '${dots(place.right) - left}'],
    ...['-H', '${dots(place.bottom) - top}'],
    ...['-jpeg', '-jpegopt', 'quality=82,optimize=y', pdf.path],
  ]);
}

Future<Uint8List> _run(String tool, List<String> arguments) async {
  final process = await Process.start(tool, arguments);
  await process.stdin.close().onError<Object>((_, _) {});
  final out = process.stdout.fold(
    BytesBuilder(copy: false),
    (all, some) => all..add(some),
  );
  final err = process.stderr.transform(const Utf8Decoder(allowMalformed: true));
  final said = err.join();
  final code = await process.exitCode.timeout(
    _patience,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return process.exitCode;
    },
  );
  final bytes = (await out).takeBytes();
  if (code != 0) throw _ToolError('$tool failed ($code): ${await said}');
  return bytes;
}
