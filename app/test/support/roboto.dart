import 'dart:io';

import 'package:flutter/services.dart';

/// The font the app is drawn in. The test's own font has no bold: the engine
/// fattens it past its box, where the contrast sample takes the smear for the
/// background.
Future<void> loadRoboto() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$weight.ttf').readAsBytes();
    loader.addFont(bytes.then(ByteData.sublistView));
  }
  await loader.load();
}
