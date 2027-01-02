/// From the start of the lock to its end: it locks, it opens for the right
/// reasons only, and a failure never leaves it open.
library;

import 'dart:async';
import 'dart:io';

import 'package:book_guard_gate/src/gate_program.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatelock_window/gatelock_window.dart';

import 'support.dart';

const _pause = Duration(milliseconds: 20);

const _noQueue = QueueResult(
  waited: Duration.zero,
  blockedBy: [],
  timedOut: false,
);

/// One run of the program.
class _Run {
  new(
    this.bench, {
    bool isDemo = false,
    Future<QueueResult> Function(Arbiter)? waitTurn,
  }) {
    code = GateProgram(
      bench.check,
      bench.jobs,
      isDemo: isDemo,
      screen: screen,
      vt: quietVt([]),
      runtimeDir: bench.runtime,
      waitTurn: waitTurn ?? (_) async => _noQueue,
      photoPause: _pause,
      creditPause: _pause,
    ).run((window, _) => shown.add(window));
    unawaited(code.then((_) => isOver = true));
    addTearDown(() async {
      if (!isOver) await shown.single.close();
      await code;
    });
  }

  final GateBench bench;
  final screen = FakeScreen();
  final shown = <GateWindow>[];
  bool isOver = false;
  late final Future<int> code;

  /// Long enough for some looks.
  Future<void> wait() => Future.delayed(const Duration(milliseconds: 400));

  void expectLocked() {
    expect(isOver, isFalse);
    expect(screen.held, isTrue);
    expect(shown, hasLength(1));
  }

  Future<void> expectOpen() async {
    expect(await code.timeout(const Duration(seconds: 30)), 0);
    expect(screen.held, isFalse);
    expect(screen.asked.last, 'hide');
    expect(
      bench.runtime
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.contains('book_guard')),
      isEmpty,
    );
  }
}

void main() {
  test('it locks, and enough pages open it', () async {
    final bench = GateBench();
    final run = _Run(bench);
    await run.wait();
    run.expectLocked();
    expect(bench.looks, greaterThan(1));
    bench.credit(1);
    await run.wait();
    run.expectLocked();
    bench.credit(300, id: 'session:two');
    await run.expectOpen();
  });

  test('pages that came while it waited: no lock', () async {
    final bench = GateBench();
    final run = _Run(
      bench,
      waitTurn: (_) async {
        bench.credit(300);
        return _noQueue;
      },
    );
    expect(await run.code, 0);
    expect(run.shown, isEmpty);
    expect(run.screen.asked, isEmpty);
    expect(bench.runtime.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('a failure of the wait still locks', () async {
    final bench = GateBench();
    final run = _Run(bench, waitTurn: (_) async => throw StateError('turn'));
    await run.wait();
    run.expectLocked();
    expect(bench.warnings.join(), contains('turn'));
  });

  test('photos that cannot be read and a broken ledger keep it', () async {
    final bench = GateBench()..onLook = () => throw StateError('camera');
    final run = _Run(bench);
    await run.wait();
    run.expectLocked();
    expect(bench.warnings.join(), contains('camera'));
    bench.breakLedger();
    await run.wait();
    run.expectLocked();
  });

  test('the demo takes no turn and no keys of others', () async {
    final bench = GateBench();
    final run = _Run(
      bench,
      isDemo: true,
      waitTurn: (_) async => throw StateError('no turn in a demo'),
    );
    await run.wait();
    expect(run.shown.single.policy.kind, GrabKind.local);
    expect(run.shown.single.policy.disableVt, isFalse);
    expect(bench.warnings.join(), isNot(contains('no turn')));
  });

  group('in the evening', () {
    test('pages without the bonus keep it, and the bonus opens it', () async {
      final bench = GateBench(isEvening: true)
        ..onLook = () => throw StateError('only the ledger counts');
      final run = _Run(bench);
      await run.wait();
      run.expectLocked();
      bench.credit(300, bonus: false);
      await run.wait();
      run.expectLocked();
      bench.credit(0, id: 'bonus:one');
      await run.expectOpen();
    });

    test('a ledger that breaks counts as unpaid', () async {
      final bench = GateBench(isEvening: true);
      final run = _Run(bench);
      await run.wait();
      bench.breakLedger();
      await run.wait();
      run.expectLocked();
    });
  });
}
