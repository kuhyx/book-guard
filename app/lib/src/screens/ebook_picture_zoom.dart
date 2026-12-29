import 'package:book_guard_app/src/ebook_picture.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A picture's pixels once its bytes are there: blank until then, and a grey
/// frame when the picture is not on the device and the PC is off.
class PictureImage extends StatelessWidget {
  /// Shows [bytes].
  const new(this.bytes, {super.key});

  /// The JPEG; null when there is none to show.
  final Future<Uint8List?> bytes;

  static const _frame = ColoredBox(
    color: Color(0xFFEEEEEE),
    child: Center(
      child: Icon(
        Icons.image_outlined,
        color: Color(0xFF888888),
        semanticLabel: 'Picture not loaded',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, loaded) => switch (loaded.data) {
      null when loaded.connectionState != ConnectionState.done =>
        const SizedBox.shrink(),
      null => _frame,
      final data => Image.memory(
        data,
        semanticLabel: 'Picture in the book',
        errorBuilder: (_, _, _) => _frame,
      ),
    },
  );
}

/// Shows [picture] over the whole screen, to pinch and drag. Its button,
/// back, Escape or a volume key goes back to the text; the reading session
/// runs on meanwhile.
Future<void> zoomPicture(
  BuildContext context,
  BookPicture picture,
  Future<Uint8List?> bytes,
) => showPhoto(
  context,
  child: _KeysClose(
    child: SizedBox(
      width: picture.width.toDouble(),
      height: picture.height.toDouble(),
      child: PictureImage(bytes),
    ),
  ),
);

/// Closes its route on the reader's own keys.
class _KeysClose extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    void close() {
      // A second key on the way out must not close the reader too.
      if (route?.isCurrent ?? false) Navigator.of(context).pop();
    }

    return CallbackShortcuts(
      bindings: {
        for (final key in [
          LogicalKeyboardKey.escape,
          LogicalKeyboardKey.audioVolumeDown,
          LogicalKeyboardKey.audioVolumeUp,
        ])
          SingleActivator(key): close,
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
