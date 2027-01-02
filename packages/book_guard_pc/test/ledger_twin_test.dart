/// The ledger in Dart and in Python: the same rows give the same bytes.
library;

import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/src/ledger.dart';
import 'package:test/test.dart';

import 'twin.dart';

void main() {
  late Directory folder;
  late File key;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('book_guard_ledger');
    key = File('${folder.path}/key')..writeAsStringSync('a key of the test');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  final random = Random(7);
  const texts = ['', 'Zażółć', 'a "quote"\n', '\u{1f4d6}', 'tab\t\\', '12'];
  const zones = ['+00:00', '+01:00', '', 'Z', '.25+00:00', '.123456+02:00'];
  Entry row(int at) => Entry(
    id: 'session:${random.nextInt(40)}#$at',
    kind: const ['credit', 'reject', 'book', 'escape'][random.nextInt(4)],
    day: '2026-11-${10 + random.nextInt(20)}',
    amount: random.nextInt(60),
    detail: {for (final name in texts.skip(1)) name: texts[random.nextInt(6)]},
    createdAt: random.nextInt(12) == 0
        ? 'no time'
        : '2026-11-${10 + random.nextInt(20)}T0${random.nextInt(9)}:15:00'
              '${zones[random.nextInt(6)]}',
    device: 'pc',
  );
  Map<String, Object?> wire(Entry entry) => {
    ...entry.payload()..remove('entry_id'),
    'entry_id': entry.id,
  };

  test('both append, merge and read the same', () async {
    for (var round = 0; round < 12; round++) {
      final (ours, theirs) = (
        File('${folder.path}/dart$round.json'),
        File('${folder.path}/python$round.json'),
      );
      final ledger = LedgerFile(ours, key, warn: (_) {});
      Map<String, Object?> job(String verb, List<Entry> rows) => {
        'do': verb,
        'ledger': theirs.path,
        'key': key.path,
        'rows': rows.map(wire).toList(),
      };
      final first = [for (var at = 0; at < 20; at++) row(at)];
      first.add(first[3]);
      expect([
        for (final entry in first) ledger.append(entry),
      ], await askPython('ledger_twin.py', job('append', first)));
      expect(ours.readAsBytesSync(), theirs.readAsBytesSync());

      // A forged row stays in the file, and is not read.
      final text = ours.readAsStringSync().replaceFirst('"pc"', '"px"');
      ours.writeAsStringSync(text);
      theirs.writeAsStringSync(text);
      final more = [first[5], for (var at = 20; at < 40; at++) row(at)];
      expect(
        ledger.merge(more),
        await askPython('ledger_twin.py', job('merge', more)),
      );
      expect(ours.readAsBytesSync(), theirs.readAsBytesSync());

      final read = ledger.load().entries;
      expect([
        for (final entry in read) entry.payload(),
      ], await askPython('ledger_twin.py', job('load', const [])));
      expect(read, hasLength(lessThan(first.length + more.length - 2)));
    }
  });
}
