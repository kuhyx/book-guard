import 'dart:async';

import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/screens/book_cues.dart';
import 'package:book_guard_app/src/screens/ebook_reader.dart';
import 'package:book_guard_app/src/screens/reading_settings.dart';
import 'package:book_guard_app/src/screens/session_times.dart' show hhmm;
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:book_guard_app/src/ui/icon_field.dart';
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// The Read tab's way into in-app reading: a reader button with the
/// estimated page (`≈ N`) for the current book once the PC has a page map
/// for it (a clock and the start time while a session runs). A session read
/// here asks for nothing more: leaving the reader queues it and the PC
/// credits it.
///
/// The book's text and map are downloaded once and kept on the device, so
/// the reader opens with the PC and the network both gone.
class EbookEntry extends StatefulWidget {
  /// Creates the entry.
  const new({
    required this.api,
    required this.state,
    required this.onChanged,
    super.key,
    this.paperStart,
    this.clock = DateTime.now,
  });

  /// The PC and the device store.
  final GuardApi api;

  /// The latest snapshot (possibly the cached one).
  final GuardState? state;

  /// Refetch after a session was stopped.
  final Future<void> Function() onChanged;

  /// The page of a paper start photo still open, if any.
  final int? paperStart;

  /// Now; replaced in tests.
  final DateTime Function() clock;

  @override
  State<EbookEntry> createState() => _EbookEntryState();
}

class _EbookEntryState extends State<EbookEntry> {
  Ebook? _ebook;
  ReadingStart? _running;
  int? _position;
  bool _tried = false;
  bool _keeping = false;
  String _synced = '';

  BookInfo? get _book => widget.state?.book;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(EbookEntry old) {
    super.didUpdateWidget(old);
    // The 1 MB text is only re-read when the book or its map changed.
    if (_key(widget.state) != _key(old.state)) {
      unawaited(_load());
    } else if (widget.state != old.state) {
      unawaited(_load(book: false));
    }
  }

  String _key(GuardState? state) =>
      '${state?.book?.isbn}|${state?.book?.ebook?.version}';

  /// The kept copy at once, then the PC's newer one if there is one (only
  /// with [book]).
  Future<void> _load({bool book = true}) async {
    final api = widget.api;
    final info = _book;
    final isbn = info?.isbn ?? '';
    var ebook = !book
        ? _ebook
        : isbn.isEmpty
        ? null
        : await api.cachedEbook(isbn);
    final kept = isbn.isEmpty ? null : await api.readingStart(isbn);
    final running = kept?.resumed(widget.clock());
    final ref = info?.ebook;
    final key = _key(widget.state);
    if (ref != null && key != _synced) {
      ebook = await api.syncEbook(isbn, ref) ?? ebook;
      _synced = key;
    }
    final position = ebook != null && await api.readToEnd(ebook.map)
        ? ebook.map.end
        : isbn.isEmpty
        ? null
        : await api.readingPosition(isbn);
    if (!mounted) return;
    setState(() {
      _ebook = ebook;
      _running = running;
      _position = position;
      _tried = true;
    });
    // The button is up: the text can be read while the pictures come in.
    if (ebook == null || _keeping) return;
    _keeping = true;
    unawaited(
      widget.api.keepPictures(ebook).whenComplete(() => _keeping = false),
    );
  }

  Future<void> _open(Ebook ebook) async {
    final book = _book;
    final done = await Navigator.of(context).push<AppSession>(
      MaterialPageRoute(
        builder: (_) => EbookReaderScreen(
          api: widget.api,
          ebook: ebook,
          title: book?.title ?? '',
          latestPage: book?.latestPage,
          paperStart: widget.paperStart,
          clock: widget.clock,
        ),
      ),
    );
    await _load();
    unawaited(widget.onChanged());
    if (done != null && mounted) {
      showCue(
        context,
        const Cue(
          CueKind.ok,
          icon: Icons.chrome_reader_mode,
          semanticLabel: 'In-app reading counted',
        ),
        badge: Text(pageSpan(done.info)),
      );
    }
  }

  /// The page the reader opens on: its own place, or the paper's if later.
  int _openingPage(EbookMap map) {
    final latest = _book?.latestPage;
    final here = map.shownPage(_position ?? map.start);
    return latest != null && latest > here ? latest : here;
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final ebook = _ebook;
    final running = _running;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (ebook != null && book != null && ebook.map.isbn == book.isbn)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Row(
              children: [
                Flexible(
                  child: GlyphButton(
                    icon: Icons.chrome_reader_mode,
                    semanticLabel: running == null
                        ? 'Read in app'
                        : 'Continue reading in app',
                    filled: true,
                    onPressed: () => _open(ebook),
                    badge: running == null
                        ? Text('≈ ${_openingPage(ebook.map)}')
                        : IconNumber(
                            Icons.schedule,
                            hhmm(running.startedAt),
                            semanticLabel: 'Since',
                          ),
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.text_fields,
                    semanticLabel: 'Reading settings',
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ReadingSettingsScreen(api: widget.api),
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (book?.ebook != null && _tried)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Icon(
              Icons.cloud_download_outlined,
              size: 32,
              color: Theme.of(context).colorScheme.outline,
              semanticLabel:
                  'The book for in-app reading downloads when the PC is '
                  'reachable',
            ),
          ),
      ],
    );
  }
}
