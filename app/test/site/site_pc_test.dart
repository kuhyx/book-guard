import 'dart:convert';
import 'dart:typed_data';

import 'package:book_guard_app/site/grading.dart';
import 'package:book_guard_app/site/idb_store.dart';
import 'package:book_guard_app/site/site_pc.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';

void main() {
  var now = DateTime(2026, 3, 10, 12);
  late SitePc pc;
  var n = 0;

  setUp(() {
    now = DateTime(2026, 3, 10, 12);
    pc = SitePc(MemoryStore(), clock: () => now);
  });

  Future<Map<String, dynamic>> state() async =>
      jsonDecode((await pc.getText('Reading/state.json'))!)
          as Map<String, dynamic>;

  Future<void> photo(String label, int page) async {
    final name = 'Reading/inbox/${label}_${n++}.jpg';
    await pc.put(name, Uint8List.fromList([n]));
    await pc.put('$name.json', utf8.encode(jsonEncode({'page': page})));
  }

  Future<Map<String, dynamic>> read(int pages, Duration took) async {
    await photo('start', 10);
    now = now.add(took);
    await photo('stop', 10 + pages - 1);
    return ((await state())['sessions'] as List).last as Map<String, dynamic>;
  }

  Future<String?> summarize(Object? session, String text) async {
    await pc.put(
      'Reading/requests/r.json',
      utf8.encode(
        jsonEncode({
          'id': 'r',
          'type': 'summary',
          'session_id': session,
          'summary': text,
        }),
      ),
    );
    return await pc.getText('Reading/responses/r');
  }

  test('a fresh browser opens with the sample, one summary waiting', () async {
    final s = await state();
    expect(s['book'], isNotNull);
    expect(s['todo'], hasLength(1));
  });

  test('35 seconds a page makes a read count, less does not', () async {
    expect(
      (await read(3, const Duration(seconds: 105)))['status'],
      'needs-quiz',
    );
    expect((await read(3, const Duration(seconds: 104)))['status'], 'too-fast');
  });

  test('a quick second stop on the same page is a retake', () async {
    await photo('start', 10);
    now = now.add(const Duration(seconds: 20));
    await photo('stop', 10);
    expect((await state())['open_start'], isNotNull);
    expect(await pc.openRead(), isNotNull);
  });

  test('a short summary fails at once', () async {
    final s = await read(3, const Duration(minutes: 5));
    expect(await summarize(s['id'], 'short'), contains('"passed":false'));
  });

  test('the pasted verdict credits the pages', () async {
    final s = await read(3, const Duration(minutes: 5));
    expect(await summarize(s['id'], 'x' * minSummaryChars), isNull);
    final waiting = (await pc.awaiting()).single;
    expect(waiting.prompt, contains('pages 10-12'));
    await pc.grade(waiting.id, parseVerdict('{"passed": true}')!);
    final done = ((await state())['sessions'] as List).last as Map;
    expect(done['status'], 'credited');
    expect(await pc.getText('Reading/responses/r'), contains('passed'));
  });

  test('a failed grade can be rewritten against its checklist', () async {
    final s = await read(3, const Duration(minutes: 5));
    await summarize(s['id'], 'x' * minSummaryChars);
    await pc.grade(
      '${s['id']}',
      parseVerdict('{"passed": false, "missing": ["the harbour"]}')!,
    );
    await summarize(s['id'], 'y' * minSummaryChars);
    expect((await pc.awaiting()).single.prompt, contains('the harbour'));
  });

  test('reset to empty, then the visitor adds a book', () async {
    await pc.reset(sample: false);
    expect((await state())['book'], isNull);
    await pc.addBook('Mine', 'Me', 100);
    expect(((await state())['book'] as Map)['title'], 'Mine');
  });

  test('parseVerdict reads a fenced answer and refuses junk', () {
    expect(
      parseVerdict('Sure:\n```json\n{"passed": true}\n```')!.passed,
      isTrue,
    );
    expect(parseVerdict('yes'), isNull);
    expect(parseVerdict('{"passed": "yes"}'), isNull);
    expect(parseVerdict('{oops}'), isNull);
  });

  test('records survive in IndexedDB', () async {
    final factory = newIdbFactoryMemory();
    final first = SitePc(await IdbStore.open(factory, 'db'), clock: () => now);
    await first.addBook('Kept', 'Me', 50);
    final again = SitePc(await IdbStore.open(factory, 'db'), clock: () => now);
    expect(await again.getText('Reading/state.json'), contains('Kept'));
  });
}
