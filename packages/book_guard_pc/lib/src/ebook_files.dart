/// Keeps the files of the reader in the app fresh: the text of the book being
/// read, and its page map.
///
/// The PC never reads the copies of the app back, because the phone can write
/// them. It counts with its own map.
library;

import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/anchor.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_index.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_maps.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/page_map.dart';
import 'package:book_guard_pc/src/page_meaning.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';

/// The sha256 of [text].
String shaOfText(String text) => '${sha256.convert(utf8.encode(text))}';

/// The size of [file] and when it was changed, in nanoseconds: as Python says
/// it. The clock of Dart is not as fine, and a map would be made again.
(int, int) stampOf(File file) {
  final run = Process.runSync('stat', ['-L', '-c', '%s %.9Y', file.path]);
  final said = '${run.stdout}'.trim().split(' ');
  if (run.exitCode != 0 || said.length != 2) {
    throw FileSystemException('no size and time (${run.stderr})', file.path);
  }
  return (int.parse(said[0]), int.parse(said[1].replaceAll('.', '')));
}

/// Writes them.
extension EbookFiles on BookHome {
  /// The text for the app.
  File ebookText(String isbn) => File('$ebooks/$isbn.txt');

  /// The page map for the app.
  File servedMap(String isbn) => File('$ebooks/$isbn.map.json');

  /// Makes the page map of the book being read again if something that it is
  /// made of is new, and says whether it wrote anything.
  ///
  /// With [later], that is called and the pages are not matched by meaning
  /// here: that loads the model, and a photo must not wait for it.
  Future<bool> refreshEbook({
    required Embed embed,
    void Function()? later,
  }) async {
    final rows = ledger.load();
    final book = rows.books.lastOrNull;
    if (book == null || !indexFile(book.isbn).existsSync()) return false;
    final Book(:isbn, :pages) = book;
    final photos = _photographed(rows, isbn);
    final (size, changed) = stampOf(indexFile(isbn));
    final inputs = shaOfText(
      pythonJsonEncode([
        size,
        changed,
        pages,
        [for (final photo in photos) '${photo.sha}:${photo.page}']..sort(),
      ]),
    );
    final old = loadMap(isbn);
    final served = ebookText(isbn).existsSync() && servedMap(isbn).existsSync();
    if (old != null && old.inputs == inputs && served) return false;
    // What was refused once is not matched again.
    final refused = File('$ebookMaps/$isbn.refused');
    if (refused.existsSync() && refused.readAsStringSync() == inputs) {
      return false;
    }
    final index = loadIndex(isbn)!;
    final said = [for (final photo in photos) (photo.page!, photo.text)];
    var map = buildMap(index.text, said, pages);
    if (map == null) {
      // A Polish copy with an English file, or the reverse.
      final knots = later == null
          ? await knotsByMeaning(index, said, pages, embed: embed, warn: warn)
          : null;
      if (knots == null) {
        // Not matched here, or there is no model: the next run asks again.
        later?.call();
        return false;
      }
      map = mapFrom(index.text, knots, pages);
    }
    if (map == null) {
      writeText(refused, inputs);
      return false;
    }
    final sha = shaOfText(index.text);
    final json = {
      ...mapToJson(map),
      'isbn': isbn,
      'text': 'ebooks/$isbn.txt',
      'text_sha': sha,
      'chars': index.text.length,
      'estimated': true,
      'generated_at': '${Moment.utc(clock())}',
      'inputs': inputs,
    };
    if (old?.map.textSha != sha || !ebookText(isbn).existsSync()) {
      writeText(ebookText(isbn), index.text);
    }
    writeJson(ebookMap(isbn), json, indent: 1);
    writeJson(servedMap(isbn), json, indent: 1);
    return true;
  }

  /// The photos of pages of [isbn] with enough text to find them.
  List<PhotoRecord> _photographed(Ledger rows, String isbn) => [
    for (final photo in pagesOf(rows, loadPhotos()))
      if ((photo.page ?? 0) != 0 &&
          pythonStrip(photo.text).length >= minAnchorChars &&
          rows.bookAt(photo.taken)?.isbn == isbn)
        photo,
  ];
}
