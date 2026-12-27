import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/journal.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/phone_grade.dart';
import 'package:book_guard_app/src/phone_pages.dart';
import 'package:book_guard_app/src/session_info.dart';
import 'package:book_guard_app/src/summary_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';

import '../support/fake_share.dart';

Uint8List _b(String text) => Uint8List.fromList(utf8.encode(text));

final _paper = SessionInfo.fromJson(const {
  'id': 'session:aaaa-bbbb',
  'start_page': 10,
  'end_page': 24,
  'status': 'needs-quiz',
  'detail': 'sessions/s.json',
});

final String _summary = 'He went to the village and worked there. ' * 5;

void main() {
  late FakeShare share;
  late MemoryStore store;
  late GuardApi api;
  late FakePhoneClaude phone;

  setUp(() async {
    share = FakeShare()..down = true;
    store = MemoryStore();
    api = GuardApi(
      share.dav(),
      store: store,
      random: Random(1),
      pollEvery: Duration.zero,
      timeout: const Duration(milliseconds: 50),
    );
    PhoneClaude.instance = phone = FakePhoneClaude(
      answer: const PhoneAnswer(data: {'verdict': 'ok'}),
    );
  });

  Future<void> submit(SessionInfo session) async {
    await api.markGrading(session.id);
    await api.sendQueued('summary', {
      'session_id': session.id,
      'summary': _summary,
    }, wait: false);
    await askPhoneIfUnsent(api, session, null, _summary);
  }

  Future<PhoneNote> note() async => (await phoneNotes(api)).single;

  group('paper pages', () {
    test("the PC's transcripts, kept while it was reachable", () async {
      share
        ..down = false
        ..putText(
          'Reading/sessions/s.json',
          jsonEncode({
            'photos': [
              {'role': 'start', 'page': 10, 'text': 'First page.'},
              {'role': 'check', 'page': 17, 'text': 'Middle page.'},
              {'role': 'end', 'page': 24, 'text': 'Last page.'},
              {'role': 'other', 'text': '  '},
            ],
          }),
        );
      await keepSessionDetail(api, _paper);
      share.down = true;
      await keepSessionDetail(api, _paper); // the kept copy stays
      await submit(_paper);
      final ask = phone.asks.single;
      expect(ask.prompt, contains('Middle page.'));
      expect(ask.files, isEmpty);
      expect(ask.local?.prompt, contains('Last page.'));
    });

    test('else the two photos, which only Claude can read', () async {
      for (final (sha, name, label) in [
        ('aaaa1111', 'one.jpg', 'start'),
        ('bbbb2222', 'two.jpg', 'stop'),
      ]) {
        await api.journal.add(
          JournalEntry(
            name: name,
            label: label,
            sha: sha,
            takenAt: DateTime(2026, 12, 27),
          ),
        );
        await store.write('photos/$name', _b('jpg'));
      }
      await submit(_paper);
      final ask = phone.asks.single;
      expect(ask.files.map((f) => f.name), ['start.jpg', 'stop.jpg']);
      expect(ask.tools, ['Read']);
      expect(ask.local, isNull);
    });

    test('with neither, the phone says it cannot check', () async {
      await submit(_paper);
      expect((await note()).error, 'no_pages');
      await keepSessionDetail(
        api,
        SessionInfo.fromJson(const {'id': 'x'}),
      ); // no detail file at all
      expect(await store.list(phoneDetailPrefix), isEmpty);
    });
  });
}
