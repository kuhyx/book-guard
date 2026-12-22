/// A drawn book page, for visitors with no book at hand.
library;

import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';

/// The opening of Herman Melville's Moby-Dick (1851, public domain).
const sampleText =
    'Call me Ishmael. Some years ago - never mind how long precisely - having '
    'little or no money in my purse, and nothing particular to interest me on '
    'shore, I thought I would sail about a little and see the watery part of '
    'the world. It is a way I have of driving off the spleen and regulating '
    'the circulation.';

/// A PNG of a page. [stamp] is printed at its foot, so two photos never have
/// the same bytes (a session is named after their hashes).
Future<XFile> samplePage(DateTime stamp) async {
  const width = 600.0;
  const height = 800.0;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawRect(
      const ui.Rect.fromLTWH(0, 0, width, height),
      ui.Paint()..color = const ui.Color(0xFFF4EFE2),
    );
  void text(String value, double top, double size) {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size))
      ..pushStyle(ui.TextStyle(color: const ui.Color(0xFF222222)))
      ..addText(value);
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: width - 120));
    canvas.drawParagraph(paragraph, ui.Offset(60, top));
  }

  text(sampleText, 80, 26);
  text('sample page, drawn ${stamp.toIso8601String()}', height - 60, 14);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return XFile.fromData(
    data!.buffer.asUint8List(),
    name: 'page.png',
    mimeType: 'image/png',
  );
}
