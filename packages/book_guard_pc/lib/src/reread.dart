/// The reader gives a filed photo the number that it came without.
///
/// `box`: the phone read the number inside a box that the reader drew.
/// `type_page`: the reader typed it, as the page shows none. Both are taken as
/// they are. Only a photo that is no page yet can get one: a page may be part
/// of a session that counts already.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/inbox.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/ocr.dart';
import 'package:book_guard_pc/src/page_truth.dart';
import 'package:book_guard_pc/src/photo_context.dart';
import 'package:book_guard_pc/src/photo_file.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/requests.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:book_guard_pc/src/sidecar.dart';
import 'package:book_guard_pc/src/write_lock.dart';

// Against a slip of the finger: no book here has more.
const _lastPage = 9999;

/// Gives photos their number.
extension Reread on BookHome {
  /// The `box` request.
  Future<Response> boxPhoto(
    Map<String, Object?> request,
    PageReader read,
  ) async {
    final name = request['photo'];
    if (name is! String || !isBox(request['box'])) return Response.no('no_box');
    return await exclusive(dataFolder, () async {
      final photos = loadPhotos();
      final record = await _named(photos, name, request);
      if (_unusable(record) case final refusal?) return refusal;
      if (record!.kind == PhotoWord.page && record.status == PhotoWord.ok) {
        return Response.no('already_read', data: {'page': record.page});
      }
      if (!filedPhoto(record).existsSync()) return Response.no('photo_gone');
      final page = request['page'];
      if (page is! int) return Response.no('no_page');
      photos[record.sha] = await _asPage(record, page, read);
      savePhotos(photos);
      return Response.ok('read', data: {'page': page});
    });
  }

  /// The `type_page` request.
  Future<Response> typePage(
    Map<String, Object?> request,
    PageReader read,
  ) async {
    final (name, page) = (request['photo'], request['page']);
    if (name is! String || page is! int || page < 1 || page > _lastPage) {
      return Response.no('bad_page');
    }
    return await exclusive(dataFolder, () async {
      final photos = loadPhotos();
      final record = await _named(photos, name, request);
      if (record == null && File('$inbox/$name').existsSync()) {
        // The number comes right behind the photo.
        throw Deferred('$name is not read yet');
      }
      if (_unusable(record) case final refusal?) return refusal;
      if (record!.page != null) {
        return Response.no('already_read', data: {'page': record.page});
      }
      if (record.kind != PhotoWord.page && record.kind != 'other') {
        return Response.no('refused');
      }
      final filed = filedPhoto(record);
      if (!filed.existsSync()) return Response.no('photo_gone');
      final others = {...photos}..remove(record.sha);
      final context = contextOf(name, record.taken, others, ledger.load());
      photos[record.sha] = await _asPage(
        record,
        page,
        read,
        source: PhotoWord.typed,
      );
      savePhotos(photos);
      final offered = request['ocr_page'];
      keepMisread(
        filed,
        record.sha,
        context,
        read: offered is int ? offered : null,
        page: page,
      );
      return Response.ok('read', data: {'page': page});
    });
  }

  // The photo [name], with a time: one that was refused for want of it gets it
  // from its file, or from the phone.
  Future<PhotoRecord?> _named(
    Map<String, PhotoRecord> photos,
    String name,
    Map<String, Object?> request,
  ) async {
    final record = photos.values.where((one) => one.name == name).firstOrNull;
    if (record == null || record.takenAt.isNotEmpty) return record;
    final filed = filedPhoto(record);
    final photo = filed.existsSync()
        ? await openPhoto(filed, warn: warn)
        : null;
    final noted = zonedTime(request['taken_at']);
    final uploaded = Moment.parse(record.uploadedAt);
    final taken =
        photo?.takenAt ??
        (noted != null && noted > uploaded ? uploaded : noted);
    return taken == null
        ? record
        : PhotoRecord.fromRow({...record.toRow(), 'taken_at': '$taken'});
  }

  // Why [record] can be no page; null if it can. A page that came too late
  // does not get in by a number; a kept photo is in no session, so it may.
  Response? _unusable(PhotoRecord? record) {
    if (record == null || record.takenAt.isEmpty) {
      return Response.no('no_photo');
    }
    final late =
        Moment.parse(record.uploadedAt) - record.taken > maxUploadDelay &&
        !record.name.startsWith(PhotoWord.keptPrefix);
    return late ? Response.no('refused') : null;
  }

  Future<PhotoRecord> _asPage(
    PhotoRecord record,
    int page,
    PageReader read, {
    String? source,
  }) async {
    final photo = await openPhoto(filedPhoto(record), warn: warn);
    final text = photo == null ? '' : (await read(photo.upright)).text;
    return PhotoRecord.fromRow({
      ...record.toRow(),
      'kind': PhotoWord.page,
      'page': page,
      'text': text.isEmpty ? record.text : text,
      'status': PhotoWord.ok,
      'reason': '',
      'page_source': source ?? record.pageSource,
      'pencil_page': source == null ? null : record.pencilPage,
    });
  }
}
