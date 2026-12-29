import 'dart:typed_data';

/// A picture of the book, in the place the PC found for it
/// (`book_guard/_ebook_images.py`).
///
/// It is no part of the text: the offsets the page map and the sessions
/// count in are the same with and without it.
class BookPicture {
  /// Creates a picture.
  const new({
    required this.at,
    required this.file,
    required this.width,
    required this.height,
  });

  /// Parses one entry of the list; null when it is not one.
  static BookPicture? _fromJson(Object? json) => switch (json) {
    {
      'at': final int at,
      'file': final String file,
      'width': final int width,
      'height': final int height,
    }
        when width > 0 && height > 0 =>
      BookPicture(at: at, file: file, width: width, height: height),
    _ => null,
  };

  /// The pictures in `Reading/ebooks/<isbn>.images.json`, in the order of
  /// the text; none when the list was made for another text than [textSha].
  static List<BookPicture> listOf(Object? json, String textSha) {
    if (json is! Map<String, dynamic> || json['text_sha'] != textSha) {
      return const [];
    }
    final raw = json['images'];
    return raw is! List
        ? const []
        : [for (final entry in raw) ?_fromJson(entry)];
  }

  /// The start of the paragraph it stands before; the text's length when it
  /// comes after the last one.
  final int at;

  /// Its path under `Reading/`.
  final String file;

  /// Its width in pixels.
  final int width;

  /// Its height in pixels.
  final int height;
}

/// Finds a picture's bytes: kept on the device, or from the PC. Null when it
/// is on neither (not downloaded yet, and offline).
typedef PictureLoader = Future<Uint8List?> Function(BookPicture picture);
