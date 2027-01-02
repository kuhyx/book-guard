/// Takes new photos from the inbox into the cache.
///
/// A photo is read and filed, or it is known and only filed, or it has to wait:
/// it still arrives, or it shows the contents and no model answers. Then it
/// stays where it is for the next pass.
///
/// The number of a page is the one that the phone sent, as the reader confirmed
/// it there; the PC reads none. Without one a photo is a barcode, or it is
/// refused and the app asks for the number.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ebook_reads.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/manual_starts.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/ocr.dart';
import 'package:book_guard_pc/src/page_truth.dart';
import 'package:book_guard_pc/src/photo_context.dart';
import 'package:book_guard_pc/src/photo_file.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/sidecar.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/thumbs.dart';
import 'package:book_guard_pc/src/toc.dart';

const _pictures = ['.jpg', '.jpeg', '.png', '.webp'];

/// Gives the text of a photo of the contents; throws a [ModelUnavailable].
typedef ContentsReader = Future<String> Function(Uint8List jpeg);

/// What reads the photos.
typedef PhotoReaders = ({
  PageReader page,
  BarcodeReader barcode,
  ContentsReader contents,
});

/// What a pass did.
class InboxResult {
  /// The photos it read.
  final List<PhotoRecord> read = [];

  /// How many it knew.
  int duplicates = 0;

  /// The names of those that wait.
  List<String> deferred = [];

  /// The numbers of the barcodes.
  final List<String> isbns = [];

  /// The chapters of each photo of the contents.
  final List<List<Chapter>> contents = [];

  /// Adds what a later pass did.
  void add(InboxResult more) {
    read.addAll(more.read);
    duplicates += more.duplicates;
    isbns.addAll(more.isbns);
    contents.addAll(more.contents);
    deferred = more.deferred;
  }
}

typedef _Arrival = ({File file, String name, PhotoFile photo, Moment uploaded});
typedef _Known = ({
  Map<String, PhotoRecord> photos,
  Ledger ledger,
  List<Session> app,
});

/// Reads the inbox.
extension Inbox on BookHome {
  /// Where the photo of [record] is filed.
  File filedPhoto(PhotoRecord record) =>
      File('$processed/${cutHash(record.sha)}-${record.name}');

  /// Reads each photo that has arrived. The caller holds the write lock.
  ///
  /// It stops when no model answers: the next photo would fail the same way.
  Future<InboxResult> readInbox(PhotoReaders readers) async {
    final result = InboxResult();
    final files = _photosWhere((file, fresh) => !fresh);
    if (files.isEmpty) return result;
    final known = (
      photos: loadPhotos(),
      ledger: ledger.load(),
      app: appSessions(),
    );
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final photo = await openPhoto(file, warn: warn);
      if (photo == null) {
        result.deferred.add(name);
        continue;
      }
      if (known.photos.containsKey(photo.sha)) {
        await _fileAway(file, photo);
        result.duplicates++;
        continue;
      }
      final arrival = (
        file: file,
        name: name,
        photo: photo,
        uploaded: Moment.utc(file.lastModifiedSync()),
      );
      try {
        await _take(arrival, known, readers, result);
      } on ModelUnavailable catch (error) {
        warn('could not read $name ($error); it waits');
        result.deferred.add(name);
        break;
      }
    }
    return result;
  }

  /// How many photos are still on their way.
  int get photosArriving => _photosWhere((file, fresh) => fresh).length;

  Future<void> _take(
    _Arrival arrival,
    _Known known,
    PhotoReaders readers,
    InboxResult result,
  ) async {
    final (:file, :name, :photo, uploaded: _) = arrival;
    var rotation = 0;
    PhotoRecord record;
    if (name.startsWith(tocPrefix)) {
      final chapters = chaptersOf(await readers.contents(photo.forModel));
      if (chapters.isNotEmpty) result.contents.add(chapters);
      record = _record(
        arrival,
        kind: 'toc',
        text: [for (final (:start, :title) in chapters) '$start\t$title']
            .join('\n'),
      );
    } else {
      (record, rotation) = await _classify(arrival, known, readers);
    }
    known.photos[photo.sha] = record;
    savePhotos(known.photos);
    if (record.status == PhotoWord.rejected) {
      logError('photo', record.reason, {
        'photo': name,
        'kind': record.kind,
        'rotation': rotation,
      });
    }
    await _fileAway(file, photo, rotation);
    logReplacement(known.ledger, known.photos, record);
    result.read.add(record);
    if (record.isbn case final isbn?) result.isbns.add(isbn);
  }

  // The record of a photo, and the turn that makes its text upright.
  Future<(PhotoRecord, int)> _classify(
    _Arrival arrival,
    _Known known,
    PhotoReaders readers,
  ) async {
    final (:file, :name, :photo, :uploaded) = arrival;
    final note = readSidecar(file);
    var taken = photo.takenAt;
    if (note.takenAt case final noted? when taken == null) {
      warn('$name has no time of its own; it gets that of the phone');
      taken = noted > uploaded ? uploaded : noted;
    }
    PhotoRecord refused(String reason) =>
        _record(arrival, taken: taken, kind: 'other', reason: reason);
    if (taken == null) return (refused('no EXIF capture time'), 0);
    final kept = name.startsWith(PhotoWord.keptPrefix);
    if (uploaded - taken > maxUploadDelay && !kept) {
      return (refused('uploaded more than 7 days after it was taken'), 0);
    }
    final page = note.page;
    if (page == null) {
      final isbn = await readers.barcode(file);
      return isbn == null
          ? (refused(PhotoWord.needsNumber), 0)
          : (
              _record(arrival, taken: taken, kind: PhotoWord.isbn, isbn: isbn),
              0,
            );
    }
    keepMisread(
      file,
      photo.sha,
      contextOf(name, taken, known.photos, known.ledger, known.app),
      read: note.ocrPage,
      page: page,
    );
    final (:text, :rotation) = await readers.page(photo.upright);
    return (
      _record(
        arrival,
        taken: taken,
        kind: kept ? PhotoWord.kept : PhotoWord.page,
        page: page,
        text: text,
      ),
      rotation,
    );
  }

  PhotoRecord _record(
    _Arrival arrival, {
    required String kind,
    Moment? taken,
    int? page,
    String? isbn,
    String text = '',
    String reason = '',
  }) => PhotoRecord(
    sha: arrival.photo.sha,
    name: arrival.name,
    takenAt: '${taken ?? arrival.photo.takenAt ?? ''}',
    uploadedAt: '${arrival.uploaded}',
    kind: kind,
    page: page,
    isbn: isbn,
    text: text,
    status: reason.isEmpty ? PhotoWord.ok : PhotoWord.rejected,
    reason: reason,
  );

  Future<void> _fileAway(File file, PhotoFile photo, [int rotation = 0]) async {
    Directory(processed).createSync(recursive: true);
    final name = file.uri.pathSegments.last;
    final filed = file.renameSync('$processed/${cutHash(photo.sha)}-$name');
    final note = sidecarOf(file);
    if (note.existsSync()) note.deleteSync();
    await makeThumb(filed, rotation: rotation, opened: photo);
  }

  // The photos in the inbox that are [wanted], oldest first.
  List<File> _photosWhere(bool Function(File file, bool fresh) wanted) {
    final folder = Directory(inbox);
    if (!folder.existsSync()) return const [];
    final found = <(DateTime, File)>[];
    for (final file in folder.listSync()) {
      final path = file.path.toLowerCase();
      if (file is! File || !_pictures.any(path.endsWith)) continue;
      final stat = file.statSync();
      // Another pass took it since the list was made.
      if (stat.type == FileSystemEntityType.notFound) continue;
      final fresh = clock().difference(stat.modified) < uploadSettle;
      if (wanted(file, fresh)) found.add((stat.modified, file));
    }
    found.sort((one, other) {
      final order = one.$1.compareTo(other.$1);
      return order != 0 ? order : one.$2.path.compareTo(other.$2.path);
    });
    return [for (final (_, file) in found) file];
  }
}
