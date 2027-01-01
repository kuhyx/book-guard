import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:book_guard_app/src/page_number.dart';
import 'package:book_guard_app/src/page_reader.dart';
import 'package:book_guard_app/src/screens/box_painter.dart';
import 'package:book_guard_app/src/screens/pulse_glyph.dart';
import 'package:book_guard_app/src/screens/reject_glyph.dart';
import 'package:book_guard_app/src/screens/review_buttons.dart';
import 'package:book_guard_app/src/screens/review_geometry.dart';
import 'package:book_guard_app/src/screens/review_result.dart';
import 'package:book_guard_app/src/ui/cues.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

export 'package:book_guard_app/src/screens/review_result.dart';

/// Shows the photo upright with the page number the phone found boxed.
///
/// Wrong or missing? Tap another boxed number, drag a box around the right
/// one (read again at full resolution), or type it on the keypad.
class PhotoReview extends StatefulWidget {
  /// Creates the screen for the photo [bytes].
  const new({
    required this.bytes,
    required this.scan,
    required this.reader,
    required this.context,
    super.key,
  });

  /// The photo as stored.
  final Uint8List bytes;

  /// What the phone read off it.
  final PageScan scan;

  /// Reads a drawn box.
  final PageReader reader;

  /// What the photo was taken for.
  final PageContext context;

  @override
  State<PhotoReview> createState() => _PhotoReviewState();
}

class _PhotoReviewState extends State<PhotoReview> {
  late PageChoice _choice;

  /// The number the reader offered on opening (null: none), for corrections.
  late final int? _ocr;

  /// The chosen number's box on the preview, when known.
  Box? _shown;
  Offset? _dragFrom;
  Offset? _dragTo;
  bool _reading = false;
  int _misses = 0;

  @override
  void initState() {
    super.initState();
    _choice = choosePage(widget.scan.hits, widget.context);
    _ocr = _choice.hit?.value;
  }

  void _send() {
    final hit = _choice.hit!;
    Navigator.of(context)
        .pop(ReviewResult(page: hit.value, box: hit.box, ocrPage: _ocr));
  }

  Future<void> _type() async {
    final result = await typeReview(
      context,
      hit: _choice.hit,
      pencil: widget.scan.pencilPage,
      ocr: _ocr,
    );
    if (result != null && mounted) Navigator.of(context).pop(result);
  }

  /// Preview pixels -> stored pixels for every hit, computed both ways.
  List<(NumberHit, Box)> get _hitBoxes => [
    for (final (i, hit) in widget.scan.hits.indexed)
      (hit, widget.scan.previewHits[i]),
  ];

  void _pick(NumberHit hit, Box previewBox) => setState(() {
    _choice = PageChoice(hit);
    _shown = previewBox;
    _misses = 0;
  });

  Future<void> _readDrawn(Box previewBox) async {
    setState(() {
      _reading = true;
      _misses = 0;
    });
    final page = await widget.reader.readBox(
      widget.bytes,
      widget.scan,
      previewBox,
    );
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (page == null) {
        _misses++;
      } else {
        _choice = PageChoice(
          NumberHit(page, widget.scan.toStoredBox(previewBox)),
        );
        _shown = previewBox;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hit = _choice.hit;
    // Why the reader needs a box (or that the drawn one held no number): a
    // glyph that buzzes once, never a sentence.
    final reason = _misses > 0 ? noNumberReason : _choice.reason;
    return AppPage(
      name: 'Check the page number',
      body: SafeArea(
        child: Column(
          children: [
            if (hit == null || _misses > 0)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: RejectBadge(
                  reason,
                  buzz: true,
                  size: 32,
                  key: ValueKey((reason, _misses)),
                ),
              ),
            if (_reading) const AppProgress(),
            Expanded(child: LayoutBuilder(builder: _photo)),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: ReviewButtons(
          hit: hit,
          reading: _reading,
          onType: () => unawaited(_type()),
          onSend: _send,
        ),
      ),
    );
  }

  Widget _photo(BuildContext context, BoxConstraints space) {
    final scan = widget.scan;
    final factor = math.min(
      space.maxWidth / scan.previewWidth,
      space.maxHeight / scan.previewHeight,
    );
    final size = Size(scan.previewWidth * factor, scan.previewHeight * factor);
    final scheme = Theme.of(context).colorScheme;
    final drag = (_dragFrom, _dragTo);
    return Center(
      child: SizedBox.fromSize(
        size: size,
        child: GestureDetector(
          // The box starts where the finger touched, not ~18 px later
          // where the drag is recognised.
          dragStartBehavior: DragStartBehavior.down,
          // Pointing at the number; a key types it instead (ReviewButtons).
          excludeFromSemantics: true,
          onTapUp: (d) {
            for (final (hit, box) in _hitBoxes) {
              final rect = boxRect(box, factor).inflate(16);
              if (rect.contains(d.localPosition)) return _pick(hit, box);
            }
          },
          onPanStart: (d) => setState(() {
            _dragFrom = d.localPosition;
            _dragTo = d.localPosition;
          }),
          onPanUpdate: (d) => setState(() => _dragTo = d.localPosition),
          onPanEnd: (_) {
            // The fields, not the build's copy: the last move may not have
            // been drawn yet.
            final (from, to) = (_dragFrom, _dragTo);
            setState(() => _dragFrom = _dragTo = null);
            final box = from == null || to == null
                ? null
                : pixelBox(from, to, factor);
            if (box != null) unawaited(_readDrawn(box));
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(scan.preview, fit: BoxFit.fill),
              CustomPaint(
                painter: ReviewBoxPainter(
                  others: [for (final (_, b) in _hitBoxes) boxRect(b, factor)],
                  chosen: _chosenRect(factor),
                  drawing: dragRect(drag),
                  chosenColor: scheme.primary,
                  otherColor: scheme.outline,
                ),
              ),
              if (_choice.hit case final hit?)
                Positioned(
                  top: AppSpacing.sm,
                  left: AppSpacing.sm,
                  // The tick and the number the reader settled on; nothing
                  // to tap.
                  child: IgnorePointer(
                    child: StatusCue(
                      const Cue(CueKind.ok, semanticLabel: 'page number read'),
                      key: ValueKey(hit.value),
                      badge: Text('${hit.value}'),
                    ),
                  ),
                )
              else
                Center(
                  // A fill of its own: the photo under it may be any colour.
                  child: AppWell(
                    child: PulseGlyph(Icons.crop_free, color: scheme.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Rect? _chosenRect(double factor) {
    final shown = _shown;
    if (shown != null) return boxRect(shown, factor);
    final hit = _choice.hit;
    if (hit == null) return null;
    for (final (h, box) in _hitBoxes) {
      if (identical(h, hit)) return boxRect(box, factor);
    }
    return null;
  }
}
