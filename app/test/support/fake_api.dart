import 'dart:typed_data';

import 'package:book_guard_app/src/dav_client.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/page_number.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_share.dart';

/// One call to [FakeApi.send].
typedef SentRequest = ({String type, Map<String, Object?> body});

/// A [GuardApi] whose PC answers from fields, for widget tests.
class FakeApi extends GuardApi {
  /// Creates the fake; its own share is never touched.
  new({this.state}) : super(FakeShare().dav());

  /// The pencil suggestion kept with each queued photo.
  final Map<String, int?> pencils = {};

  /// The number OCR offered (the sidecar's `ocr_page`) per queued photo.
  final Map<String, int?> ocrs = {};

  /// What [fetchState] returns.
  GuardState? state;

  /// When set, [fetchState] throws it.
  Exception? fetchError;

  /// When set, [sendQueued] throws it: the phone could not even queue.
  Exception? queueError;

  /// When set, [fetchState] waits for it: a slow or absent PC.
  Future<void>? fetchGate;

  /// How many times the snapshot was fetched.
  int fetches = 0;

  /// Every request sent.
  final List<SentRequest> sent = [];

  /// The PC's answer; defaults to ok.
  Future<GuardResponse> Function(SentRequest request)? onSend;

  /// Uploaded photos by name.
  final Map<String, Uint8List> photos = {};

  /// Uploaded books by name.
  final Map<String, Uint8List> books = {};

  /// When set, uploads throw it.
  Exception? uploadError;

  /// Files [fetchBytes] serves, by `Reading/`-relative path.
  final Map<String, Uint8List> files = {};

  /// Every path [fetchBytes] was asked for.
  final List<String> fetched = [];

  /// What [waitFor] finds (if its test holds); null = the PC never answers.
  GuardState? awaited;

  /// What [waitForPhoto] returns per uploaded name; absent = not read yet.
  final Map<String, PhotoInfo> readings = {};

  @override
  Future<GuardState?> fetchState() async {
    fetches++;
    await fetchGate;
    final error = fetchError;
    if (error != null) throw error;
    return state;
  }

  @override
  Future<GuardResponse> send(String type, Map<String, Object?> body) async {
    final request = (type: type, body: body);
    sent.add(request);
    final answer = onSend;
    if (answer == null) return const GuardResponse(ok: true, code: 'saved');
    return await answer(request);
  }

  @override
  Future<(String, bool)> uploadPhoto(String name, Uint8List bytes) async {
    final error = uploadError;
    if (error != null) throw error;
    photos[name] = bytes;
    return (name, !offline);
  }

  /// When true, the outbox cannot reach the PC.
  bool offline = false;

  /// What the next [collectAnswers] returns (then it is emptied).
  List<LateAnswer> answers = [];

  @override
  Future<List<LateAnswer>> collectAnswers() async {
    final found = answers;
    answers = [];
    return found;
  }

  /// What each queued photo's sidecar said, by name.
  final Map<String, ({int page, Box? box})> notes = {};

  /// When each queued photo was said to be taken, by name.
  final Map<String, DateTime?> times = {};

  /// How many times the outbox was flushed.
  int flushes = 0;

  @override
  Future<int> flush() async {
    flushes++;
    return offline ? 1 : 0;
  }

  @override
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
    final error = uploadError;
    if (error != null) throw error;
    final name = safeName('${label}_$fileName');
    photos[name] = bytes;
    notes[name] = (page: page, box: box);
    times[name] = takenAt;
    pencils[name] = pencilPage;
    ocrs[name] = ocrPage;
    return name;
  }

  @override
  Future<GuardResponse> sendQueued(
    String type,
    Map<String, Object?> body, {
    bool wait = true,
  }) async {
    final error = queueError;
    if (error != null) throw error;
    if (offline || !wait) {
      sent.add((type: type, body: body));
      return const GuardResponse(ok: true, code: 'queued');
    }
    return await send(type, body);
  }

  @override
  Future<Uint8List?> fetchBytes(String path) async {
    fetched.add(path);
    return files[path];
  }

  @override
  Future<GuardState?> waitFor(bool Function(GuardState state) test) async {
    final found = awaited;
    return found != null && test(found) ? found : null;
  }

  @override
  Future<PhotoInfo?> waitForPhoto(String name) async => readings[name];

  @override
  Future<void> uploadBook(String name, Uint8List bytes) async {
    final error = uploadError;
    if (error != null) throw error;
    books[name] = bytes;
  }
}

/// A failure the tabs should show, not throw.
DavException shareDown() => const DavException('Reading/x', 500);

/// Hosts [child] the way the app does: themed, inside a Scaffold.
Future<void> pumpTab(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump();
}

/// Scrolls [finder] into view, then taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
}

/// Pumps a few frames so chained futures and setState land.
Future<void> settle(WidgetTester tester, [int frames = 5]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Waits until a page that opens or closes stands still. It slides for some
/// 0.3 s: after the 0.1 s of [settle] a button at its edge can still be off the
/// screen, so a tap on it misses.
Future<void> slideOver(WidgetTester tester) async {
  await settle(tester, 10);
  await tester.pump(const Duration(milliseconds: 400));
}

/// Taps [button], which opens a page, and waits until the page stands still.
Future<void> openPage(WidgetTester tester, Finder button) async {
  await tapVisible(tester, button);
  await slideOver(tester);
}

/// A photo reading the way the PC reports it.
PhotoInfo reading({
  String name = 'x.jpg',
  String kind = 'page',
  int? page = 19,
  String status = 'ok',
  String reason = '',
  int? pencilPage,
}) => PhotoInfo(
  name: name,
  file: 'processed/abc-$name',
  thumb: 'thumbs/abc.jpg',
  kind: kind,
  page: page,
  status: status,
  reason: reason,
  takenAt: DateTime.utc(2026, 10, 2, 18, 14),
  pencilPage: pencilPage,
);
