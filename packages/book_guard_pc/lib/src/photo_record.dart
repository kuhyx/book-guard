/// The photo cache: what each uploaded photo was read as, by its hash.
///
/// Not signed: a false row can at most make up a session, and a session counts
/// only after its summary was graded.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

/// What the texts in a [PhotoRecord] can be.
abstract final class PhotoWord {
  /// `status`: taken.
  static const ok = 'ok';

  /// `status`: not taken; `reason` says why.
  static const rejected = 'rejected';

  /// `pageSource`: the reader typed the number.
  static const typed = 'typed';

  /// `reason`: it came without the number that the phone gives.
  static const needsNumber = 'needs number';

  /// `kind`: a page.
  static const page = 'page';

  /// `kind`: a barcode.
  static const isbn = 'isbn';

  /// `kind`: a page photo that belongs to no session.
  static const kept = 'kept';

  /// How the file of a [kept] photo begins.
  static const keptPrefix = 'kept_';

  /// The name of a start that no photo shows.
  static const manualStart = 'manual-start';
}

/// One photo, as it was read.
class PhotoRecord {
  /// Creates it.
  new({
    required this.sha,
    required this.name,
    required this.takenAt,
    required this.uploadedAt,
    required this.kind,
    this.page,
    this.isbn,
    this.text = '',
    this.status = PhotoWord.ok,
    this.reason = '',
    this.pageSource = '',
    this.pencilPage,
  });

  /// Reads a row; names that this version does not know are left out.
  factory fromRow(Object? row) {
    if (row case {
      'sha': final String sha,
      'name': final String name,
      'taken_at': final String takenAt,
      'uploaded_at': final String uploadedAt,
      'kind': final String kind,
    }) {
      return PhotoRecord(
        sha: sha,
        name: name,
        takenAt: takenAt,
        uploadedAt: uploadedAt,
        kind: kind,
        page: row['page'] as int?,
        isbn: row['isbn'] as String?,
        text: row['text'] as String? ?? '',
        status: row['status'] as String? ?? PhotoWord.ok,
        reason: row['reason'] as String? ?? '',
        pageSource: row['page_source'] as String? ?? '',
        pencilPage: row['pencil_page'] as int?,
      );
    }
    throw CorruptFileError('a row of the photo cache is malformed: $row');
  }

  /// The hash of the file.
  final String sha;

  /// Its name, for a person.
  final String name;

  /// When it was taken, in ISO form; empty if the photo does not say.
  final String takenAt;

  /// When it arrived, in ISO form.
  final String uploadedAt;

  /// A page, a barcode or something else.
  final String kind;

  /// The printed page number.
  final int? page;

  /// The number of a barcode.
  final String? isbn;

  /// The text of the page; the grader sees it.
  final String text;

  /// Whether it was taken.
  final String status;

  /// Why it was not.
  final String reason;

  /// Who gave the number, if not the photo.
  final String pageSource;

  /// A number in pencil: only a proposal for the keypad.
  final int? pencilPage;

  /// [takenAt] as a time; only for a photo that was taken in.
  late final Moment taken = Moment.parse(takenAt);

  /// Its row, in the order of the Python twin.
  Map<String, Object?> toRow() => {
    'sha': sha,
    'name': name,
    'taken_at': takenAt,
    'uploaded_at': uploadedAt,
    'kind': kind,
    'page': page,
    'isbn': isbn,
    'text': text,
    'status': status,
    'reason': reason,
    'page_source': pageSource,
    'pencil_page': pencilPage,
  };
}

/// The order of photos: by time, then by hash.
int byTaken(PhotoRecord one, PhotoRecord other) {
  final order = one.taken.compareTo(other.taken);
  return order != 0 ? order : one.sha.compareTo(other.sha);
}

/// The photos that were taken in as pages, in the order of time.
List<PhotoRecord> usablePages(Map<String, PhotoRecord> photos) => [
  for (final photo in photos.values)
    if (photo.status == PhotoWord.ok && photo.kind == PhotoWord.page) photo,
]..sort(byTaken);

/// The cache on disk.
extension PhotoCache on BookHome {
  /// Every photo; no file is an empty cache, a broken one throws.
  Map<String, PhotoRecord> loadPhotos() {
    if (!photos.existsSync()) {
      warn('no photo cache at ${photos.path} yet; starting empty');
      return {};
    }
    final raw = pythonJsonDecodeBytes(photos.readAsBytesSync());
    if (raw is! Map<String, Object?>) {
      throw CorruptFileError('${photos.path} is not a photo cache');
    }
    return raw.map((sha, row) => MapEntry(sha, PhotoRecord.fromRow(row)));
  }

  /// Writes the cache anew.
  void savePhotos(Map<String, PhotoRecord> all) => writeJson(photos, {
    for (final MapEntry(key: sha, value: photo) in all.entries)
      sha: photo.toRow(),
  }, indent: 1);
}
