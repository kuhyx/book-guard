/// What the actions of the lock do: a summary, an escape, a look for photos.
library;

import 'dart:async';

import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_gate/src/lock_jobs.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GateBench bench;
  late GateState state;
  late int closed;

  Future<void> start(int sessions) async {
    bench = GateBench();
    if (sessions > 0) bench.seedSessions(sessions);
    closed = 0;
    final (:snap, :isOpen) = await bench.check.look();
    expect(isOpen, isFalse);
    expect(snap.awaitingQuiz, hasLength(sessions));
    state = GateState(bench.check, bench.jobs, snap, close: () => closed++);
  }

  test('a summary goes to the oldest session, and a good one opens', () async {
    await start(2);
    final asked = <(String, String)>[];
    bench.grade = (session, text) async {
      asked.add((session, text));
      bench.credit(300);
      return (passed: true, missing: const <String>[]);
    };
    state.summary.text = '  what it was about \n';
    final sent = state.submit();
    expect(state.isGrading, isTrue);
    await sent;
    expect(asked, [
      (state.snap.sessions.first.session.id, 'what it was about'),
    ]);
    expect(state.isGrading, isFalse);
    expect(state.summary.text, '');
    expect(closed, 1);
  });

  test('a bad one shows what is missing, and it stays locked', () async {
    await start(1);
    bench.grade = (_, _) async => (passed: false, missing: ['ants', 'bees']);
    state.summary.text = 'nothing';
    await state.submit();
    expect(state.feedback, (icon: Picto.no, detail: '- ants\n- bees'));
    expect(state.summary.text, '');
    expect(closed, 0);
  });

  test('no grader: a warning, and the text stays', () async {
    await start(1);
    state.summary.text = 'a good text';
    await state.submit();
    expect(state.feedback?.icon, Picto.warn);
    expect(state.summary.text, 'a good text');
    expect(state.isGrading, isFalse);
    expect(closed, 0);
  });

  test('no text, or no session: nothing is sent', () async {
    await start(1);
    await state.submit();
    await start(0);
    state.summary.text = 'a text';
    await state.submit();
    expect(state.feedback, isNull);
    // There is no file yet, and nothing else went wrong.
    expect(bench.warnings, everyElement(contains(' yet; ')));
  });

  test('while photos are read a summary has to wait', () async {
    await start(1);
    final photos = Completer<void>();
    bench.onLook = () => photos.future;
    final look = state.readPhotos();
    state.summary.text = 'a good text';
    await state.submit();
    expect(state.feedback, (icon: Picto.retry, detail: ''));
    expect(state.summary.text, 'a good text');
    expect(state.isGrading, isFalse);
    photos.complete();
    await look;
    bench.grade = (_, _) async => (passed: false, missing: const <String>[]);
    await state.submit();
    expect(state.feedback?.icon, Picto.no);
  });

  test('an escape needs the sentence, and there are two a month', () async {
    await start(0);
    state.escape.text = 'I am skipping';
    await state.spendEscape();
    expect(state.feedback, (icon: Picto.no, detail: escapePhrase));
    expect(closed, 0);
    state.escape.text = ' $escapePhrase ';
    await state.spendEscape();
    expect(closed, 1);
    for (final day in ['2027-01-02', '2027-01-03']) {
      bench.home.ledger.append(
        Entry(id: 'escape:$day', kind: Kind.escape, day: day),
      );
    }
    await state.refresh();
    await state.spendEscape();
    expect(state.feedback, (icon: Picto.no, detail: ''));
  });

  test('after the end nothing is said or closed', () async {
    await start(1);
    final graded = Completer<Graded>();
    bench.grade = (_, _) => graded.future;
    state.summary.text = 'a text';
    final sent = state.submit();
    state.stop();
    bench.credit(300);
    graded.complete((passed: true, missing: const <String>[]));
    await sent;
    expect(state.feedback, isNull);
    expect(closed, 0);
  });
}
