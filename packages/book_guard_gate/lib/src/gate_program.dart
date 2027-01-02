/// From the start of the lock program to its exit code.
library;

import 'dart:async';
import 'dart:io';

import 'package:book_guard_gate/src/gate_screen.dart';
import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_gate/src/lock_jobs.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:flutter/widgets.dart';
import 'package:gatelock_window/gatelock_window.dart';

/// One run of the lock.
class GateProgram {
  /// A lock by the rules of [check].
  new(
    this.check,
    this.jobs, {
    required this.isDemo,
    required this.screen,
    this.vt,
    this.runtimeDir,
    this.waitTurn = waitForTurn,
    this.photoPause = kPhotoPause,
    this.creditPause = kCreditPoll,
  });

  /// The rules, over the files.
  final LockCheck check;

  /// The slow work.
  final LockJobs jobs;

  /// Whether it takes nothing from other programs, and can be closed.
  final bool isDemo;

  /// The X server.
  final XScreen screen;

  /// The consoles; null for the real ones.
  final VtSwitch? vt;

  /// The folder of the claims; null for the real one.
  final Directory? runtimeDir;

  /// Waits behind the stronger locks.
  final Future<QueueResult> Function(Arbiter arbiter) waitTurn;

  /// Between two looks for photos.
  final Duration photoPause;

  /// Between two looks at the ledger, in the evening.
  final Duration creditPause;

  GateLog get _warn => check.home.warn;

  /// Locks until enough is read. [show] draws the window.
  ///
  /// Two of these may run at once, and the second one waits: to end it with the
  /// code 0 would tell the evening chain that the reading is paid.
  Future<int> run(void Function(GateWindow window, Widget app) show) async {
    final policy = GrabPolicy(
      kind: isDemo ? GrabKind.local : GrabKind.global,
      disableVt: !isDemo,
    );
    final arbiter = Arbiter(
      'book_guard',
      check.isEvening ? eveningRank : lockRank,
      grab: policy.kind.name,
      disableVt: policy.disableVt,
      runtimeDir: runtimeDir,
      warn: _warn,
    );
    // A failure must not leave the screen open.
    try {
      arbiter.publish();
      if (!isDemo) await waitTurn(arbiter);
    } on Object catch (error, stack) {
      check.home.warn('no turn, locking now: $error\n$stack');
    }
    // What was owed before a long wait may be read by now.
    final (:snap, :isOpen) = await check.look();
    if (isOpen) {
      arbiter.release();
      check.home.warn('the lock is not needed any more');
      return 0;
    }
    return await _lock(arbiter, policy, snap, show);
  }

  Future<int> _lock(
    Arbiter arbiter,
    GrabPolicy policy,
    Snapshot snap,
    void Function(GateWindow window, Widget app) show,
  ) async {
    var code = 0;
    final window = GateWindow(
      screen: screen,
      arbiter: arbiter,
      vt: vt,
      policy: policy,
    );
    final state = GateState(
      check,
      jobs,
      snap,
      close: () => unawaited(window.close()),
    );
    show(
      window,
      GateApp(
        window: window,
        surface: (context, at) => GateScreen(
          state: state,
          window: window,
          at: at,
          isDemo: isDemo,
          onEnd: check.isEvening
              ? () {
                  code = EveningExit.endEvening;
                  unawaited(window.close());
                }
              : null,
        ),
      ),
    );
    await window.open(wait: false);
    final timers = [
      Timer.periodic(photoPause, (_) => unawaited(state.readPhotos())),
      if (check.isEvening)
        watchCredit(
          [check.home.ledger.file.path],
          isDone: () async => (await check.look()).isOpen,
          onCredit: () => unawaited(window.close()),
          poll: creditPause,
          warn: _warn,
        ),
    ];
    await window.closed;
    for (final timer in timers) {
      timer.cancel();
    }
    state.stop();
    return code;
  }
}
