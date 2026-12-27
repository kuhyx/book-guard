import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_app/src/capture.dart';
import 'package:book_guard_app/src/dav_client.dart';
import 'package:book_guard_app/src/error_log.dart';
import 'package:book_guard_app/src/guard_response.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/iso_offset.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/outbox.dart';
import 'package:book_guard_app/src/page_number.dart';
import 'package:book_guard_app/src/phone_grade.dart';
import 'package:book_guard_app/src/photo_reports.dart';
import 'package:book_guard_app/src/responses.dart';
import 'package:book_guard_app/src/snapshot.dart';
import 'package:book_guard_app/src/upload_log.dart';

export 'package:book_guard_app/src/capture.dart';
export 'package:book_guard_app/src/guard_response.dart';
export 'package:book_guard_app/src/photo_reports.dart';
export 'package:book_guard_app/src/snapshot.dart';

/// book-guard's file protocol over the dufs share (see the Python side's
/// `_requests.py`): read `state.json`, drop request files, poll responses,
/// upload photos and book files. Every path is under `Reading/`, the only
/// folder the app's dufs login can reach.
///
/// Offline first: photos, their sidecar notes, summaries and error entries
/// go through the [outbox] on the device and reach the PC whenever it
/// answers; the last snapshot is kept in [store] so the app still shows
/// where the reading stands with no network at all.
class GuardApi {
  /// An API over [dav]; [store] (memory if not given) keeps the outbox.
  new(
    this.dav, {
    Random? random,
    Duration? pollEvery,
    Duration? timeout,
    LocalStore? store,
    String host = 'phone',
  }) : _random = random ?? Random.secure(),
       _pollEvery = pollEvery ?? const Duration(seconds: 2),
       _timeout = timeout ?? const Duration(minutes: 5),
       store = store ?? MemoryStore() {
    outbox = Outbox(this.store, dav);
    eventbox = Outbox(this.store, dav, dir: 'eventbox/');
    errors = ErrorLog(this.store, outbox, host: host, events: eventbox);
    outbox.onSent = UploadLog(errors).call;
    outbox.beforeSend = (path) => withdrawPhoneAsk(this, path);
    journal = Journal(this.store);
    captures = Captures(this.store);
  }

  /// The share.
  final DavClient dav;

  /// The device's own storage.
  final LocalStore store;

  /// Everything waiting to go to the PC.
  late final Outbox outbox;

  /// The ids of the phone questions this run of the app has open.
  final phoneAsking = <String>{};

  /// The device's failures, mirrored to the PC's `errors.jsonl`.
  late final ErrorLog errors;

  /// Every photo taken here.
  late final Journal journal;

  /// Photos back from the camera and not queued yet.
  late final Captures captures;

  /// The photo pipeline's lifecycle events, bound for the PC's
  /// `logs/phone-events.jsonl`; apart from [outbox] so they never count as
  /// photos waiting.
  late final Outbox eventbox;

  final Random _random;
  final Duration _pollEvery;
  final Duration _timeout;
  late final _responses = Responses(
    dav,
    pollEvery: _pollEvery,
    timeout: _timeout,
  );

  static const _root = 'Reading';
  static const _pending = 'pending/';

  /// The latest snapshot (kept for [cachedState]), or null if none yet.
  Future<GuardState?> fetchState() async {
    final text = await dav.getText('$_root/state.json');
    if (text == null) return null;
    final state = GuardState.fromJson(jsonDecode(text) as Map<String, dynamic>);
    await store.write(snapshotFile, Uint8List.fromList(utf8.encode(text)));
    // Its photo list is only the newest 40: what it shows read stays read.
    await journal.markSeen(state);
    return state;
  }

  /// Sends the outbox, then lifecycle events; returns items still waiting.
  Future<int> flush() async {
    final waiting = await outbox.flush();
    await eventbox.flush();
    return waiting;
  }

  /// A fresh request id the PC accepts (`[A-Za-z0-9_-]{8,64}`).
  String newId() =>
      List.generate(24, (_) => _random.nextInt(16).toRadixString(16)).join();

  /// Sends one request and waits for the PC's answer -- for lookups and
  /// edits, which mean nothing offline.
  ///
  /// Grading a summary takes the PC ~10-30 s; a PC that is off answers when
  /// it next boots, so a timeout is "not yet", not "no".
  Future<GuardResponse> send(String type, Map<String, Object?> body) async {
    final id = newId();
    final payload = {'id': id, 'type': type, ...body};
    await dav.put(
      '$_root/requests/$id.json',
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    return await _responses.wait(id) ?? _notYet;
  }

  /// The PC has not answered yet.
  static const _notYet = GuardResponse(ok: false, code: 'not_yet');

  /// Queues one request on the device and, if the PC is reachable, waits
  /// for its answer. Offline it stays queued; the answer is picked up by
  /// [collectAnswers] later, named by its [type]. [wait] false: `queued` at
  /// once, sent on the next refresh (kuhy, 2026-11-24: never wait).
  Future<GuardResponse> sendQueued(
    String type,
    Map<String, Object?> body, {
    bool wait = true,
  }) async {
    final id = newId();
    final payload = {'id': id, 'type': type, ...body};
    await outbox.put(
      'requests/$id.json',
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    await store.write('$_pending$id', Uint8List.fromList(utf8.encode(type)));
    if (!wait || await flush() > 0) {
      // Kept on the phone: it goes to the PC (and is graded) once reachable.
      return const GuardResponse(ok: true, code: 'queued');
    }
    final answer = await _responses.wait(id);
    if (answer == null) return _notYet;
    await store.delete('$_pending$id');
    return answer;
  }

  /// Answers to queued requests that arrived since; each is returned once.
  Future<List<LateAnswer>> collectAnswers() async {
    final found = <LateAnswer>[];
    for (final name in await store.list(_pending)) {
      final id = name.substring(_pending.length);
      final response = await _responses.take(id);
      if (response == null) continue;
      final what = utf8.decode(await store.read(name) ?? const []);
      await store.delete(name);
      if (!response.ok) {
        await store.write('$refusedPrefix$id', Uint8List.fromList(const [1]));
      }
      found.add((what: what, response: response));
    }
    return found;
  }

  /// Stores a photo on the device and queues it (sidecar note first) for the
  /// PC's inbox. [page] is the number sent (the PC takes it as is, so a photo
  /// never goes without one), [box] where it is printed when the phone read
  /// it, [ocrPage] the number OCR offered on the review screen (the sidecar's
  /// `ocr_page`, omitted when it offered none), [isbn] the book it is for,
  /// [pencilPage] a pencilled number kept only as a keypad pre-fill.
  /// Returns its upload name; call [outbox] `flush` to send.
  Future<String> queuePhoto(
    String label,
    String fileName,
    Uint8List bytes, {
    required int page,
    Box? box,
    int? ocrPage,
    DateTime? takenAt,
    String? isbn,
    int? pencilPage,
  }) async {
    final name = safeName('${label}_$fileName');
    final taken = takenAt ?? DateTime.now();
    final note = {
      'page': page,
      // The session clock should the camera write no time the PC can read.
      'taken_at': isoWithOffset(taken),
      if (box != null) 'box': [box.left, box.top, box.right, box.bottom],
      'ocr_page': ?ocrPage,
    };
    await outbox.put(
      'inbox/$name.json',
      Uint8List.fromList(utf8.encode(jsonEncode(note))),
    );
    await outbox.put('inbox/$name', bytes);
    await store.write('photos/$name', bytes);
    await journal.add(
      JournalEntry(
        name: name,
        label: label,
        sha: photoSha(bytes),
        takenAt: taken,
        page: page,
        isbn: isbn,
        pencilPage: pencilPage,
      ),
    );
    await prunePhotos();
    return name;
  }

  /// Queues a photo that is not session evidence (a contents page) and
  /// tries to send it; returns the name it goes under and whether it went.
  Future<(String, bool)> uploadPhoto(String name, Uint8List bytes) async {
    final safe = safeName(name);
    await outbox.put('inbox/$safe', bytes);
    return (safe, await flush() == 0);
  }

  /// A file under `Reading/` (a thumbnail, a photo), or null.
  Future<Uint8List?> fetchBytes(String path) => dav.getBytes('$_root/$path');

  /// Polls the snapshot until [test] holds, or gives up after the timeout.
  Future<GuardState?> waitFor(bool Function(GuardState state) test) async {
    final deadline = DateTime.now().add(_timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(_pollEvery);
      final state = await fetchState();
      if (state != null && test(state)) return state;
    }
    return null;
  }

  /// The PC's reading of the photo uploaded as [name]; null if it has not
  /// read it before the timeout (the PC may be off).
  Future<PhotoInfo?> waitForPhoto(String name) async {
    final state = await waitFor((s) => s.photos.any((p) => p.name == name));
    return state?.photos.firstWhere((p) => p.name == name);
  }

  /// Uploads an ebook file for the current book.
  Future<void> uploadBook(String name, Uint8List bytes) =>
      dav.put('$_root/books/${safeName(name)}', bytes);
}
