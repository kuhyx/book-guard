import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_app/src/ebook_paragraphs.dart';
import 'package:book_guard_app/src/ebook_picture.dart';
import 'package:book_guard_app/src/screens/ebook_picture_zoom.dart';
import 'package:book_guard_app/src/screens/ebook_reader_input.dart';
import 'package:book_guard_app/src/screens/reading_style.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// The book's pictures: which stand before which paragraph, and which are
/// laid out right now, so a page turn never cuts one in two.
class BookPictures {
  /// Places [all] among [paragraphs].
  new(List<BookPicture> all, BookParagraphs paragraphs, this.load)
    : _paragraphs = paragraphs.length {
    for (final picture in all) {
      final i = paragraphs.indexOf(picture.at);
      final before = paragraphs.all[i].start >= picture.at ? i : i + 1;
      (_before[before] ??= []).add(picture);
    }
  }

  /// Finds a picture's bytes.
  final PictureLoader load;

  final int _paragraphs;
  final Map<int, List<BookPicture>> _before = {};
  final Set<BuildContext> _shown = {};

  /// The pictures before paragraph [i]; the number of paragraphs gives those
  /// after the last one.
  List<BookPicture> before(int i) => _before[i] ?? const [];

  /// [paragraph], the [i]th, with the pictures before it (after the last one
  /// too): one list item, so the text a picture stands before is always laid
  /// out with it.
  Widget around(
    int i,
    Widget paragraph, {
    required double fontSize,
    required double viewportHeight,
  }) {
    final above = before(i);
    final below = i == _paragraphs - 1 ? before(i + 1) : const <BookPicture>[];
    if (above.isEmpty && below.isEmpty) return paragraph;
    Widget show(BookPicture picture) => PictureView(
      picture: picture,
      pictures: this,
      fontSize: fontSize,
      viewportHeight: viewportHeight,
    );
    return Column(
      children: [...above.map(show), paragraph, ...below.map(show)],
    );
  }

  /// How far a page turn in [direction] goes: [full], less when a picture is
  /// cut at the edge of [viewport] ahead (it opens the next page), more when
  /// one read whole just now would leave a piece of itself behind.
  double step(int direction, double full, RenderBox viewport) {
    var step = full;
    final height = viewport.size.height;
    for (final context in _shown) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = top + box.size.height;
      // Its two sides, as distances from the edge the turn leaves by.
      final (near, far) = direction > 0
          ? (top, bottom)
          : (height - bottom, height - top);
      if (far > height + 0.5) {
        if (near > 0.5 && near < height) step = min(step, near);
      } else if (near < full && far > full) {
        step = max(step, min(far, height));
      }
    }
    return step;
  }
}

/// One picture in the text column, its room kept before it is loaded, so
/// the text never jumps.
///
/// A tap on its sides turns the page like one on the text; a tap in the
/// middle, or a long press anywhere on it, opens it full screen.
class PictureView extends StatefulWidget {
  /// Creates the view of [picture], one of [pictures].
  const new({
    required this.picture,
    required this.pictures,
    required this.fontSize,
    required this.viewportHeight,
    super.key,
  });

  /// What to show.
  final BookPicture picture;

  /// The book's pictures.
  final BookPictures pictures;

  /// The text's font size: it sets the column's width.
  final double fontSize;

  /// The height the text scrolls through.
  final double viewportHeight;

  @override
  State<PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<PictureView> {
  late final Future<Uint8List?> _bytes = widget.pictures.load(widget.picture);

  void _open() => unawaited(zoomPicture(context, widget.picture, _bytes));

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final line = ReadingStyle.lineOf(widget.fontSize);
    final (width, height) = (widget.picture.width, widget.picture.height);
    final scale = [
      1.0,
      ReadingStyle.measure(widget.fontSize) / width,
      (screen - 2 * ReadingStyle.sideMargin) / width,
      // With a line above and below it still fits on one screen.
      max(line, widget.viewportHeight - 2 * line) / height,
    ].reduce(min);
    final middle = screen * (1 - 2 * ReaderInput.tapZone);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: line / 2),
      child: Center(
        child: _Shown(
          on: widget.pictures._shown,
          // Its own thing to a screen reader, not a part of the paragraph.
          child: Semantics(
            container: true,
            child: AppTap(
              onTap: null,
              onLongPress: _open,
              child: SizedBox(
                width: width * scale,
                height: height * scale,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PictureImage(_bytes),
                    Center(
                      child: SizedBox(
                        width: middle,
                        height: double.infinity,
                        child: AppTap(
                          label: 'Picture full screen',
                          onTap: _open,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lists its context in [on] for as long as it is laid out.
class _Shown extends StatefulWidget {
  const new({required this.on, required this.child});

  final Set<BuildContext> on;
  final Widget child;

  @override
  State<_Shown> createState() => _ShownState();
}

class _ShownState extends State<_Shown> {
  @override
  void initState() {
    super.initState();
    widget.on.add(context);
  }

  @override
  void dispose() {
    widget.on.remove(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
