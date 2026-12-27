import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:book_guard_app/src/backup_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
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

final _ebook = SessionInfo.fromJson(const {
  'id': 'session:ebook-abc',
  'start_page': 10,
  'end_page': 25,
  'pages': 15,
  'status': 'needs-quiz',
  'estimated': true,
});

final String _summary = 'He went to the village and worked there. ' * 5;

PhoneAnswer _verdict(String verdict, {String engine = 'claude'}) =>
    PhoneAnswer(data: {'verdict': verdict}, engine: engine);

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
    PhoneClaude.instance = phone = FakePhoneClaude(answer: _verdict('ok'));
    await store.write('$phoneTextPrefix${_ebook.id}', _b('Ala ma kota.'));
  });

  Future<void> submit(SessionInfo session, [String? summary]) async {
    await api.markGrading(session.id);
    await api.sendQueued('summary', {
      'session_id': session.id,
      'summary': summary ?? _summary,
    }, wait: false);
    await askPhoneIfUnsent(api, session, null, summary ?? _summary);
  }

  Future<PhoneNote> note() async => (await phoneNotes(api)).single;

  group('the grade stays with the PC', () {
    test('no phone answer can reach the unlock', () async {
      phone.answer = const PhoneAnswer(
        text: 'SECRET',
        data: {
          'verdict': 'ok',
          'ok': true,
          'passed': true,
          'code': 'passed',
          'feedback': 'SECRET',
          'missing': ['SECRET'],
        },
      );
      await submit(_ebook);

      // The phone's own note: the verdict and nothing of the model's words.
      final key = '$phoneNotePrefix${_ebook.id}';
      expect(jsonDecode(utf8.decode((await store.read(key))!)), {
        'span': _ebook.span,
        'verdict': 'ok',
        'by': 'phoneClaude',
      });
      // Never mirrored out of the app.
      expect(MirroredStore.mirrors(key), isFalse);
      expect(MirroredStore.mirrors('$phoneTextPrefix${_ebook.id}'), isFalse);
      expect(MirroredStore.mirrors('${phoneDetailPrefix}x'), isFalse);
      // Still with the grader, and no answer for the app to act on.
      expect(await api.gradingSince(_ebook.id), isNotNull);
      expect(share.files, isEmpty);

      // The PC comes back: it gets the one request, as it was queued.
      share.down = false;
      expect(await api.collectAnswers(), isEmpty);
      expect(await api.flush(), 0);
      final path = share.files.keys.single;
      expect(path, startsWith('Reading/requests/'));
      final sent = jsonDecode(share.text(path)!) as Map<String, dynamic>;
      expect(sent..remove('id'), {
        'type': 'summary',
        'session_id': _ebook.id,
        'summary': _summary,
      });
      for (final request in share.requests) {
        expect(request.body, isNot(contains('SECRET')));
        expect(request.body, isNot(contains('verdict')));
        expect(request.url.path, isNot(contains('phone_')));
      }
      expect(await api.collectAnswers(), isEmpty);
    });

    test(
      'whatever the phone answers, the rest of the app is the same',
      () async {
        // All that the app holds or sends, outside the phone's own notes. The
        // grading mark's value is a time, so only its presence counts.
        Future<Map<String, String>> outsidePhone() async => {
          for (final key in await store.list(''))
            if (!key.startsWith('phone_'))
              // An outbox key starts with the time it was queued.
              key.replaceFirst(
                RegExp(r'(?<=^outbox/)\d+'),
                'T',
              ): key.startsWith('grading/')
                  ? ''
                  : base64Encode((await store.read(key))!),
        };

        final seen = <Map<String, String>>[];
        for (final ask in <void Function()>[
          () => phone.answer = _verdict('ok'),
          () => phone.answer = _verdict('contradicts'),
          () => phone.answer = _verdict('passed'),
          () => phone.error = const PhoneClaudeException('failed'),
          () => phone.error = const PhoneClaudeException(
            PhoneClaudeException.notInstalled,
          ),
        ]) {
          store = MemoryStore();
          api = GuardApi(
            share.dav(),
            store: store,
            random: Random(1),
            pollEvery: Duration.zero,
            timeout: const Duration(milliseconds: 50),
          );
          phone.error = null;
          ask();
          await store.write('$phoneTextPrefix${_ebook.id}', _b('Ala ma kota.'));
          await submit(_ebook);
          seen.add(await outsidePhone());
          expect(share.files, isEmpty);
        }
        // Without the Claude app (the last one) nothing is asked.
        expect(phone.asks, hasLength(4));
        expect(seen.first, isNotEmpty);
        for (final other in seen.skip(1)) {
          expect(other, seen.first);
        }
      },
    );

    test('with the PC reachable the phone is not asked', () async {
      share.down = false;
      await submit(_ebook);
      expect(phone.asks, isEmpty);
      expect(await phoneNotes(api), isEmpty);
    });

    test('a late answer is dropped once the PC has graded', () async {
      final answer = Completer<PhoneAnswer>();
      phone.onAsk = (_) => answer.future;
      final asked = submit(_ebook);
      while (phone.asks.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      await api.doneGrading(_ebook.id);
      answer.complete(_verdict('ok'));
      await asked;
      expect(await store.list(phoneNotePrefix), isEmpty);
    });

    test('grading over or sent again, the note is gone', () async {
      await submit(_ebook);
      expect(await phoneNotes(api), hasLength(1));
      await api.markGrading(_ebook.id);
      expect(await phoneNotes(api), isEmpty);
      await submit(_ebook);
      await api.cancelGrading(_ebook.id);
      expect(await phoneNotes(api), isEmpty);
      await submit(_ebook);
      await api.doneGrading(_ebook.id);
      expect(await phoneNotes(api), isEmpty);
      expect(await store.list(phoneTextPrefix), isEmpty);
    });
  });

  group('what the phone says', () {
    test('the small model is named as such', () async {
      phone.answer = _verdict('contradicts', engine: 'local');
      await submit(_ebook);
      expect((await note()).by, AnsweredBy.phoneModel);
      expect((await note()).verdict, 'contradicts');
      expect(phone.asks.single.local, isNotNull);
      expect(phone.asks.single.tools, isEmpty);
      expect(phone.asks.single.prompt, contains('Ala ma kota.'));
    });

    test('an answer outside the fixed words is not shown', () async {
      phone.answer = _verdict('it was about SECRET');
      await submit(_ebook);
      expect((await note()).verdict, isNull);
      expect((await note()).error, 'model_error');
      phone.answer = const PhoneAnswer(text: 'SECRET');
      await submit(_ebook);
      expect((await note()).error, 'model_error');
    });

    test('a failure leaves only its code', () async {
      phone.error = const PhoneClaudeException('limit', 'SECRET');
      await submit(_ebook);
      expect((await note()).error, 'limit');
      phone
        ..error = null
        ..onAsk = (_) => throw const FormatException('x');
      await submit(_ebook);
      expect((await note()).error, 'failed');
    });

    test('without the Claude app nothing changes', () async {
      phone.error = const PhoneClaudeException(
        PhoneClaudeException.notInstalled,
      );
      await submit(_ebook);
      expect(await phoneNotes(api), isEmpty);
    });

    test('a too short summary and missing pages are not asked', () async {
      await submit(_ebook, 'short');
      expect((await note()).error, 'too_short');
      await store.delete('$phoneTextPrefix${_ebook.id}');
      await submit(_ebook);
      expect((await note()).error, 'no_pages');
      expect(phone.asks, isEmpty);
    });
  });

  group('a question still open', () {
    late Completer<PhoneAnswer> answer;

    setUp(() {
      answer = Completer<PhoneAnswer>();
      phone.onAsk = (_) => answer.future;
    });

    late Future<void> running;

    Future<void> open() async {
      running = submit(_ebook);
      while (phone.asks.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    GuardApi restarted() => GuardApi(
      share.dav(),
      store: store,
      pollEvery: Duration.zero,
      timeout: const Duration(milliseconds: 50),
    );

    test('is on disk before it is asked', () async {
      await open();
      expect((await phoneNotes(api)).single.asking, isTrue);
      answer.complete(_verdict('ok'));
      await running;
      expect((await phoneNotes(api)).single.verdict, 'ok');
    });

    test('goes on while the PC is off', () async {
      await open();
      expect(await api.flush(), 1);
      expect(phone.cancelled, isEmpty);
      answer.complete(_verdict('ok'));
      await running;
    });

    test('is withdrawn before the summary goes to the PC', () async {
      await open();
      share.down = false;
      expect(await api.flush(), 0);
      await running;
      expect(phone.cancelled, [phone.asks.single.id]);
      expect(await phoneNotes(api), isEmpty);
    });

    test('holds the summary while it cannot be withdrawn', () async {
      await open();
      phone.cancelConfirmed = false;
      share.down = false;
      expect(await api.flush(), 1);
      expect(share.files, isEmpty);
      answer.complete(_verdict('ok'));
      await running;
    });

    test('is asked again under its id after a restart', () async {
      await open();
      final first = phone.asks.single.id;
      phone.onAsk = null;
      await resumePhoneAsks(restarted());
      expect(phone.asks.last.id, first);
      expect(phone.asks, hasLength(2));
      expect((await phoneNotes(api)).single.verdict, 'ok');
    });

    test('is withdrawn after a restart too, before the PC gets it', () async {
      await open();
      share.down = false;
      final again = restarted();
      expect(await again.flush(), 0);
      expect(phone.cancelled, [phone.asks.single.id]);
      await resumePhoneAsks(again);
      expect(phone.asks, hasLength(1));
      expect(await phoneNotes(api), isEmpty);
    });

    test('is withdrawn when the summary is taken back', () async {
      await open();
      await api.cancelGrading(_ebook.id);
      await running;
      expect(phone.cancelled, [phone.asks.single.id]);
      expect(await phoneNotes(api), isEmpty);
    });
  });

  test('without the Claude app nothing is noted, however short', () async {
    phone.error = const PhoneClaudeException(PhoneClaudeException.notInstalled);
    await submit(_ebook, 'short');
    expect(await store.list(phoneNotePrefix), isEmpty);
  });

  test('a summary the PC already has is not put to the phone', () async {
    share.down = false;
    await api.markGrading(_ebook.id);
    await api.sendQueued('summary', {
      'session_id': _ebook.id,
      'summary': _summary,
    }, wait: false);
    await api.flush();
    share.down = true;
    await api.sendQueued('summary', {'session_id': 'other'}, wait: false);
    await askPhoneIfUnsent(api, _ebook, null, _summary);
    expect(phone.asks, isEmpty);
    expect(await store.list(phoneNotePrefix), isEmpty);
  });
}
