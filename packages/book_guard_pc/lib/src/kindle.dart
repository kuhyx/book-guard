/// Reads the text out of a Kindle book: MOBI, AZW and AZW3.
///
/// Written from the description of the format on the MobileRead wiki. Only the
/// text is read; pictures, notes on the layout and the contents are not.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

const _none = 1;
const _palmDoc = 2;
const _huffCdic = 17480;
const _utf8 = 65001;
const _newFormat = 8;
const _flowTable = 192;
const _endFlags = 242;
const _huffRecord = 112;
// The signs that Windows put where Latin 1 has control signs.
const _windows = '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ';

/// The file is no Kindle book that can be read.
class KindleError implements Exception {
  /// Creates it.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// What is in a Kindle file.
sealed class KindleText {
  const new();
}

/// The old format, or the new one ([isNew]): HTML.
class KindleHtml extends KindleText {
  /// Creates it.
  const new(this.html, {required this.isNew});

  /// The pages.
  final String html;

  /// Whether it is of the KF8 format, with styles and proper HTML.
  final bool isNew;
}

/// A PDF file in a Kindle one.
class KindlePdf extends KindleText {
  /// Creates it.
  const new(this.bytes);

  /// The PDF file.
  final Uint8List bytes;
}

/// Reads the whole file [bytes]. Throws a [KindleError].
KindleText readKindle(Uint8List bytes) {
  try {
    return _Kindle(_recordsOf(bytes)).read();
  } on KindleError {
    rethrow;
  } on Object catch (error) {
    // A damaged file leads to places that are not there.
    throw KindleError('the file is damaged ($error)');
  }
}

List<Uint8List> _recordsOf(Uint8List bytes) {
  if (bytes.length < 78 || latin1.decode(bytes.sublist(60, 68)) != 'BOOKMOBI') {
    throw const KindleError('not a Kindle book');
  }
  final data = ByteData.sublistView(bytes);
  final count = data.getUint16(76);
  final starts = [
    for (var at = 0; at < count; at++) data.getUint32(78 + 8 * at),
    bytes.length,
  ];
  return [
    for (var at = 0; at < count; at++)
      Uint8List.sublistView(bytes, starts[at], starts[at + 1]),
  ];
}

bool _begins(Uint8List record, String sign) =>
    record.length >= sign.length &&
    latin1.decode(record.sublist(0, sign.length)) == sign;

class _Kindle {
  const new(this._records);

  final List<Uint8List> _records;

  KindleText read() {
    // A file with both formats has the new one after this record.
    final border = _records.indexWhere(
      (record) => record.length == 8 && _begins(record, 'BOUNDARY'),
    );
    final first = border + 1;
    final head = ByteData.sublistView(_records[first]);
    if (head.getUint16(12) != 0) throw const KindleError('the book is locked');
    final length = head.getUint32(20);
    final version = head.getUint32(36);
    final flags = length >= 228 && version >= 5 ? head.getUint16(_endFlags) : 0;
    final unpack = _unpackOf(head, first);
    final text = BytesBuilder(copy: false);
    for (var at = 1; at <= head.getUint16(8); at++) {
      text.add(unpack(_withoutEnd(_records[first + at], flags)));
    }
    final all = text.takeBytes();
    if (_begins(all, '%MOP')) return KindlePdf(_pdfIn(all));
    final isNew = version == _newFormat;
    final part = isNew ? _firstFlow(all, head, first) : all;
    final html = head.getUint32(28) == _utf8
        ? utf8.decode(part, allowMalformed: true)
        : _fromWindows(part);
    return KindleHtml(html, isNew: isNew);
  }

  Uint8List Function(Uint8List) _unpackOf(ByteData head, int first) {
    switch (head.getUint16(0)) {
      case _none:
        return (record) => record;
      case _palmDoc:
        return _unpackPalmDoc;
      case _huffCdic:
        final at = first + head.getUint32(_huffRecord);
        final count = head.getUint32(_huffRecord + 4);
        return _Huffman(_records.sublist(at, at + count)).unpack;
      case final int other:
        throw KindleError('packed in an unknown way ($other)');
    }
  }

  // The pages; the flows after it are styles and drawings.
  Uint8List _firstFlow(Uint8List all, ByteData head, int first) {
    final at = first + head.getUint32(_flowTable);
    if (at >= _records.length || !_begins(_records[at], 'FDST')) return all;
    final end = ByteData.sublistView(_records[at]).getUint32(16);
    return Uint8List.sublistView(all, 0, min(end, all.length));
  }
}

// Each text record has a few bytes at its end that are no text.
Uint8List _withoutEnd(Uint8List record, int flags) {
  var size = record.length;
  for (var left = flags >> 1; left != 0; left >>= 1) {
    if (left & 1 == 0) continue;
    var length = 0;
    var shift = 0;
    for (var at = size - 1; at >= 0; at--) {
      length |= (record[at] & 0x7f) << shift;
      shift += 7;
      if (record[at] & 0x80 != 0 || shift >= 28) break;
    }
    size -= length;
  }
  if (flags & 1 != 0 && size > 0) size -= (record[size - 1] & 3) + 1;
  return Uint8List.sublistView(record, 0, max(size, 0));
}

Uint8List _unpackPalmDoc(Uint8List packed) {
  final out = <int>[];
  for (var at = 0; at < packed.length;) {
    final byte = packed[at++];
    if (byte >= 1 && byte <= 8) {
      out.addAll(packed.sublist(at, min(at + byte, packed.length)));
      at += byte;
    } else if (byte < 0x80) {
      out.add(byte);
    } else if (byte >= 0xc0) {
      out
        ..add(0x20)
        ..add(byte ^ 0x80);
    } else if (at < packed.length) {
      final pair = byte << 8 | packed[at++];
      final back = (pair >> 3) & 0x7ff;
      if (back == 0 || back > out.length) {
        throw const KindleError('the packed text is damaged');
      }
      for (var left = (pair & 7) + 3; left > 0; left--) {
        out.add(out[out.length - back]);
      }
    }
  }
  return Uint8List.fromList(out);
}

Uint8List _pdfIn(Uint8List all) {
  final text = latin1.decode(all);
  final start = text.indexOf('%PDF');
  if (start < 0) throw const KindleError('there is no PDF in it');
  return Uint8List.sublistView(all, start);
}

String _fromWindows(Uint8List bytes) =>
    String.fromCharCodes(bytes.map(_signOfWindows));

int _signOfWindows(int byte) =>
    byte >= 0x80 && byte < 0xa0 ? _windows.codeUnitAt(byte - 0x80) : byte;

/// The codes of a HUFF record with the phrases of the CDIC ones after it.
class _Huffman {
  new(List<Uint8List> records) {
    final codes = records.first;
    if (!_begins(codes, 'HUFF')) throw const KindleError('no table of codes');
    final data = ByteData.sublistView(codes);
    final short = data.getUint32(8);
    final long = data.getUint32(12);
    for (var at = 0; at < 256; at++) {
      _short.add(data.getUint32(short + 4 * at));
    }
    for (var length = 1; length <= 32; length++) {
      final at = long + 8 * (length - 1);
      _least.add(data.getUint32(at) << (32 - length));
      _most.add(((data.getUint32(at + 4) + 1) << (32 - length)) - 1);
    }
    records.skip(1).forEach(_addPhrases);
  }

  final List<int> _short = [];
  // By the length of the code; there is none of length 0.
  final List<int> _least = [0];
  final List<int> _most = [0];
  final List<Uint8List> _phrases = [];
  final List<bool> _ready = [];

  void _addPhrases(Uint8List record) {
    if (!_begins(record, 'CDIC')) throw const KindleError('no phrases');
    final data = ByteData.sublistView(record);
    final count = min(
      1 << data.getUint32(12),
      data.getUint32(8) - _phrases.length,
    );
    for (var at = 0; at < count; at++) {
      final start = 16 + data.getUint16(16 + 2 * at);
      final size = data.getUint16(start);
      _phrases.add(
        Uint8List.sublistView(record, start + 2, start + 2 + (size & 0x7fff)),
      );
      _ready.add(size & 0x8000 != 0);
    }
  }

  Uint8List unpack(Uint8List packed) => _unpack(packed, 0);

  Uint8List _unpack(Uint8List packed, int depth) {
    if (depth > 32) throw const KindleError('a phrase has itself in it');
    final out = BytesBuilder(copy: false);
    final bits = packed.length * 8;
    for (var at = 0; at < bits;) {
      final code = _bitsAt(packed, at);
      final entry = _short[code >> 24];
      var length = entry & 0x1f;
      if (length == 0) throw const KindleError('an unknown code');
      var most = ((entry >> 8) + 1 << (32 - length)) - 1;
      if (entry & 0x80 == 0) {
        while (code < _least[length]) {
          length++;
        }
        most = _most[length];
      }
      at += length;
      if (at > bits) break;
      final which = (most - code) >> (32 - length);
      if (!_ready[which]) {
        _phrases[which] = _unpack(_phrases[which], depth + 1);
        _ready[which] = true;
      }
      out.add(_phrases[which]);
    }
    return out.takeBytes();
  }

  // The 32 bits from [at] on, with zeros after the end.
  int _bitsAt(Uint8List packed, int at) {
    var value = 0;
    final from = at >> 3;
    for (var byte = from; byte < from + 5; byte++) {
      value = value << 8 | (byte < packed.length ? packed[byte] : 0);
    }
    return (value >> (8 - (at & 7))) & 0xffffffff;
  }
}
