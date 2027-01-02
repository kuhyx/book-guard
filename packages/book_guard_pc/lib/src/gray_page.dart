/// A page in shades of gray, and what makes its text easy to read.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const _inkGain = 3;

// Three passes of a box this wide are Pillow's Gaussian blur of 30 pixels.
const _boxReach = 29;
const _boxEdge = 0.4916666666666667;

/// The size that fits into [edge] on both sides; never a larger one.
(int, int) fitInto(int edge, int width, int height) {
  if (width <= edge && height <= edge) return (width, height);
  int of(int side, int longest) => max(1, (side * edge / longest).round());
  return width >= height
      ? (edge, of(height, width))
      : (of(width, height), edge);
}

/// One byte a pixel, line by line.
class GrayPage {
  /// Creates it.
  const new(this.width, this.height, this.pixels);

  /// The brightness of [image], as Pillow counts it.
  factory of(img.Image image) {
    final rgb = image
        .convert(format: img.Format.uint8, numChannels: 3)
        .getBytes(order: img.ChannelOrder.rgb);
    final pixels = Uint8List(image.width * image.height);
    for (var at = 0, from = 0; at < pixels.length; at++, from += 3) {
      final (red, green, blue) = (rgb[from], rgb[from + 1], rgb[from + 2]);
      pixels[at] = (red * 19595 + green * 38470 + blue * 7471 + 0x8000) >> 16;
    }
    return GrayPage(image.width, image.height, pixels);
  }

  /// Pixels in a line.
  final int width;

  /// Lines.
  final int height;

  /// The brightness of each.
  final Uint8List pixels;

  /// This page, [angle] degrees counter-clockwise: 0, 90, 180 or 270.
  GrayPage turned(int angle) {
    if (angle == 0) return this;
    final half = angle == 180;
    final (wide, high) = half ? (width, height) : (height, width);
    final out = Uint8List(pixels.length);
    for (var y = 0, at = 0; y < high; y++) {
      for (var x = 0; x < wide; x++, at++) {
        out[at] = switch (angle) {
          90 => pixels[x * width + width - 1 - y],
          180 => pixels[pixels.length - 1 - at],
          _ => pixels[(height - 1 - x) * width + y],
        };
      }
    }
    return GrayPage(wide, high, out);
  }

  /// This page, small enough for [edge]; it is not made larger.
  GrayPage shrunk(int edge) {
    final (wide, high) = fitInto(edge, width, height);
    if (wide == width && high == height) return this;
    final lines = _resample(pixels, width, height, wide);
    return GrayPage(wide, high, _resample(lines, height, wide, high));
  }

  /// Ink on white, whatever the light: the page less its own blurred
  /// background, then stretched. A curved page is darker near the spine.
  GrayPage flattened() {
    final background = _blurred(_blurred(pixels, width, height), height, width);
    final out = Uint8List(pixels.length);
    for (var at = 0; at < out.length; at++) {
      final ink = max(0, background[at] - pixels[at]);
      out[at] = 255 - min(255, ink * _inkGain);
    }
    return GrayPage(width, height, out);
  }

  /// The file that Tesseract reads from its input.
  Uint8List toPgm() {
    final head = ascii.encode('P5\n$width $height\n255\n');
    return Uint8List(head.length + pixels.length)
      ..setAll(0, head)
      ..setAll(head.length, pixels);
  }
}

// Blurs each line of [width] pixels, and gives the page on its side: done
// twice, both ways are blurred and the page stands again.
Uint8List _blurred(Uint8List pixels, int width, int height) {
  final out = Uint8List(pixels.length);
  const full = 1 << 24;
  const weight = full ~/ ((_boxReach + _boxEdge) * 2 + 1);
  const edge = (full - (_boxReach * 2 + 1) * weight) ~/ 2;
  var (line, next) = (Uint8List(width), Uint8List(width));
  for (var y = 0; y < height; y++) {
    line.setRange(0, width, pixels, y * width);
    for (var pass = 0; pass < 3; pass++) {
      int at(int x) => line[x < 0 ? 0 : (x >= width ? width - 1 : x)];
      var sum = 0;
      for (var x = -_boxReach - 1; x < _boxReach; x++) {
        sum += at(x);
      }
      for (var x = 0; x < width; x++) {
        final (left, right) = (at(x - _boxReach - 1), at(x + _boxReach + 1));
        sum += at(x + _boxReach) - left;
        next[x] = (sum * weight + (left + right) * edge + full ~/ 2) >> 24;
      }
      (line, next) = (next, line);
    }
    for (var x = 0; x < width; x++) {
      out[x * height + y] = line[x];
    }
  }
  return out;
}

// Makes each line of [width] pixels [wide] long with Pillow's bicubic filter,
// and gives the page on its side.
Uint8List _resample(Uint8List pixels, int width, int height, int wide) {
  final out = Uint8List(wide * height);
  final scale = width / wide;
  final reach = 2 * max(1, scale);
  for (var x = 0; x < wide; x++) {
    final center = (x + 0.5) * scale;
    final first = max(0, (center - reach + 0.5).toInt());
    final last = min(width, (center + reach + 0.5).toInt());
    final weights = Float64List(last - first);
    var total = 0.0;
    for (var at = 0; at < weights.length; at++) {
      final far = (first + at - center + 0.5) / max(1, scale);
      total += weights[at] = _bicubic(far.abs());
    }
    for (var y = 0; y < height; y++) {
      var sum = 0.0;
      for (var at = 0, from = y * width + first; at < weights.length; at++) {
        sum += pixels[from + at] * weights[at];
      }
      out[x * height + y] = (sum / total).round().clamp(0, 255);
    }
  }
  return out;
}

double _bicubic(double far) => switch (far) {
  < 1 => (1.5 * far - 2.5) * far * far + 1,
  < 2 => ((-0.5 * far + 2.5) * far - 4) * far + 2,
  _ => 0,
};
