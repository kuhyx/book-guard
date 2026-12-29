/// `state.json`'s `book.ebook` (split out of `guard_state.dart`, which
/// re-exports it).
library;

/// Where the in-app reader's text and page map are on the share.
class EbookRef {
  /// Creates a reference.
  const new({
    required this.map,
    required this.text,
    required this.textSha,
    this.generatedAt = '',
    this.images = '',
    this.imagesSha = '',
  });

  /// Parses `book.ebook`; null when the book has no page map.
  static EbookRef? fromJson(Object? json) => json is Map<String, dynamic>
      ? EbookRef(
          map: '${json['map'] ?? ''}',
          text: '${json['text'] ?? ''}',
          textSha: '${json['text_sha'] ?? ''}',
          generatedAt: '${json['generated_at'] ?? ''}',
          images: '${json['images'] ?? ''}',
          imagesSha: '${json['images_sha'] ?? ''}',
        )
      : null;

  /// The map's path under `Reading/`.
  final String map;

  /// The text's path under `Reading/`.
  final String text;

  /// sha256 (hex) of the text's UTF-8 bytes.
  final String textSha;

  /// When the PC built the map: a newer one is downloaded.
  final String generatedAt;

  /// The path under `Reading/` of the list of the book's pictures; empty
  /// when it has none.
  final String images;

  /// Changes with that list.
  final String imagesSha;

  /// Changes whenever the PC has something newer to download.
  String get version => '$generatedAt|$imagesSha';
}
