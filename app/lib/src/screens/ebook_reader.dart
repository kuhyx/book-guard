import 'dart:async';

import 'package:book_guard_app/src/ebook_paragraphs.dart';
import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/screens/ebook_picture_view.dart';
import 'package:book_guard_app/src/screens/ebook_reader_input.dart';
import 'package:book_guard_app/src/screens/ebook_scroll.dart';
import 'package:book_guard_app/src/screens/ebook_session.dart';
import 'package:book_guard_app/src/screens/ebook_words.dart';
import 'package:book_guard_app/src/screens/reading_style.dart';
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The book, read in the app: the whole screen is its text, scrolled like
/// a long web post (see [ReaderInput] for the invisible controls).
///
/// Opening it is starting to read: once the place has loaded, a session
/// starts there unless one from the last 6 h is still running (the app
/// was killed mid-read). Every way out -- the swipe, system back, Escape
/// -- stops it without a question and pops with the [AppSession] when the
/// PC will count it. Leaving the app (home, screen off, swiped away) stops
/// it too, and coming back starts the next one: the PC joins the two after
/// a short break. The time counted is wall-clock with the book on screen.
class EbookReaderScreen extends StatefulWidget {
  /// Creates the reader.
  const new({
    required this.api,
    required this.ebook,
    required this.title,
    super.key,
    this.latestPage,
    this.paperStart,
    this.clock = DateTime.now,
  });

  /// The device store and the outbox.
  final GuardApi api;

  /// The downloaded book.
  final Ebook ebook;

  /// The book's title (not shown: the screen is the text).
  final String title;

  /// The newest page read (on paper or here): where to open when the
  /// reader's own position is behind it.
  final int? latestPage;

  /// The page of a paper start photo still waiting for its stop photo.
  /// Starting here closes it on the PC: the next photo is a new start.
  final int? paperStart;

  /// Now; replaced in tests.
  final DateTime Function() clock;

  @override
  State<EbookReaderScreen> createState() => _EbookReaderScreenState();
}

class _EbookReaderScreenState extends State<EbookReaderScreen> {
  /// Split once per book, however often the reader opens.
  static final _split = Expando<BookParagraphs>();

  final _scroll = GlobalKey<BookScrollState>();
  late final BookParagraphs _paragraphs = _split[widget.ebook] ??=
      BookParagraphs.split(_text);
  late final _pictures = BookPictures(
    widget.ebook.pictures,
    _paragraphs,
    (picture) => widget.api.loadPicture(_isbn, picture),
  );

  /// Where the reader opened; null until the position is loaded.
  int? _opened;

  /// The first visible character, as last settled.
  int _offset = 0;
  double _font = ReadingStyle.phoneFont;
  ReadingStart? _start;

  /// The session saved when the app was left, while the reading since goes on
  /// from it.
  AppSession? _saved;
  bool _exiting = false;

  /// Loading, leaving the app, coming back and closing, one after another.
  Future<void> _steps = Future.value();
  late final AppLifecycleListener _lifecycle;

  EbookMap get _map => widget.ebook.map;
  String get _text => widget.ebook.text;
  String get _isbn => _map.isbn;

  @override
  void initState() {
    super.initState();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    _step(_load);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _step(Future<void> Function() step) =>
      unawaited(_steps = _steps.whenComplete(step));

  /// The place on screen now; null while it still loads.
  ReadingPlace? get _here {
    if (_opened == null) return null;
    final scroll = _scroll.currentState;
    final top = scroll?.firstVisibleOffset() ?? _offset;
    return (top: top, read: scroll?.readOffset(_map.end) ?? top);
  }

  /// The place as last settled.
  ReadingPlace get _last => (top: _offset, read: _offset);

  /// The reader's own place, unless the paper reading is further on ([done]:
  /// it is not, the book was read here to its end).
  int _resume(int? saved, {required bool done}) {
    final latest = widget.latestPage;
    final paper =
        latest != null &&
        (saved == null || !done && _map.pageAt(saved) < latest);
    return wordAfter(_text, paper ? _map.startOf(latest) : saved ?? _map.start);
  }

  Future<void> _load() async {
    final api = widget.api;
    final saved = await api.readingPosition(_isbn);
    final font = await api.savedFontSize();
    final kept = await api.readingStart(_isbn);
    final done = await api.readToEnd(_map);
    if (!mounted || _exiting) return;
    final at = _resume(saved, done: done);
    setState(() {
      _opened = _offset = at;
      _font = ReadingStyle.sizeFor(font, MediaQuery.sizeOf(context).width);
    });
    final fresh = await _begin(kept, at, widget.clock());
    final paper = widget.paperStart;
    if (fresh && paper != null && mounted) {
      // Reading here closed the open paper start: its page is shown and
      // the next paper photo is a new start.
      showCue(
        context,
        const Cue(
          CueKind.warn,
          icon: Icons.photo_camera,
          semanticLabel:
              'Reading here closed the open start photo: take a new '
              'start photo when you go back to paper',
        ),
        badge: Text('$paper'),
      );
    }
  }

  /// Goes on with [kept], or starts at [top] and [now]; whether it is a new
  /// start. A book read to its end starts there: its last screen is not
  /// counted again.
  Future<bool> _begin(ReadingStart? kept, int top, DateTime now) async {
    final api = widget.api;
    final on = kept?.resumed(now);
    final offset = await api.readToEnd(_map) ? _map.end : top;
    final start =
        on ??
        ReadingStart(
          id: api.newId(),
          isbn: _isbn,
          offset: offset,
          startedAt: now,
          textSha: _map.textSha,
          before: await api.readBefore(_map, offset, now),
        );
    if (start != kept) await api.startReading(start);
    if (start.before.pages == 0) _saved = null;
    _start = start;
    return on == null;
  }

  /// The app was left: what was read goes to the PC now, because it may
  /// never come back. Too little to count is kept, its clock stopped.
  void _onHide() {
    final here = _here;
    final now = widget.clock();
    _step(() async {
      final start = _start;
      if (start == null) return;
      final api = widget.api;
      final place = here ?? _last;
      final offset = countedTo(start, place, _map, now);
      await api.savePosition(_isbn, place.top);
      if (judgeExit(start, offset, _map, now) == ReaderExit.stop) {
        _start = null;
        _saved = await api.stopReading(start, offset, _map, now);
      } else {
        await api.startReading(_start = start.paused(now));
      }
    });
  }

  /// The app is back on the book: reading goes on from here.
  void _onShow() {
    if (_exiting) return;
    final here = _here;
    final now = widget.clock();
    _step(() async {
      if (mounted) await _begin(_start, here?.top ?? _offset, now);
    });
  }

  void _settled(int offset) {
    _offset = offset;
    unawaited(widget.api.savePosition(_isbn, offset));
  }

  /// The one way out: stop (or drop) the session, then pop.
  void _exit() {
    if (_exiting) return;
    _exiting = true;
    _step(_close);
  }

  Future<void> _close() async {
    if (!mounted) return;
    final api = widget.api;
    final here = _here ?? _last;
    if (_opened != null) await api.savePosition(_isbn, here.top);
    final start = _start;
    _start = null; // over: leaving the app from here on adds nothing
    final now = widget.clock();
    final offset = countedTo(start, here, _map, now);
    var done = _saved;
    switch (judgeExit(start, offset, _map, now)) {
      case ReaderExit.none:
        break;
      case ReaderExit.underAPage || ReaderExit.tooLong:
        await api.cancelReading(_isbn);
      case ReaderExit.tooFast:
        await api.cancelReading(_isbn);
        if (mounted) {
          showCue(
            context,
            const Cue(
              CueKind.warn,
              icon: Icons.fast_forward,
              semanticLabel: 'Too fast to count: not saved',
            ),
          );
        }
      case ReaderExit.stop:
        done = await api.stopReading(start!, offset, _map, now);
    }
    if (mounted) Navigator.of(context).pop(done);
  }

  void _page(int direction) => unawaited(_scroll.currentState?.page(direction));

  @override
  Widget build(BuildContext context) {
    final opened = _opened;
    return PopScope<AppSession>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: Scaffold(
        backgroundColor: ReadingStyle.paper,
        body: ReaderInput(
          onNext: () => _page(1),
          onPrevious: () => _page(-1),
          onExit: _exit,
          child: opened == null || _paragraphs.length == 0
              ? const SizedBox.expand()
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: ReadingStyle.topPadding,
                      bottom: ReadingStyle.bottomPadding,
                    ),
                    child: BookScroll(
                      key: _scroll,
                      text: _text,
                      paragraphs: _paragraphs,
                      pictures: _pictures,
                      fontSize: _font,
                      anchor: opened,
                      onSettled: _settled,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
