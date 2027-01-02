/// The command that locks the PC.
library;

import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/day_verbs.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/lock/lock_check.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/arguments.dart';

/// It.
extension LockVerb on Program {
  /// By name.
  Map<String, Verb> get lockVerb => {
    'lock': (
      use: 'run the gate (locks only when behind pace)',
      takes: const Arguments(
        options: {
          '--production': Option.flag(),
          '--evening': Option.flag(),
          '--today': Option(),
        },
      ),
      run: _lock,
    ),
  };

  Future<int> _lock(Map<String, Object> values) async {
    final isReal = values.containsKey('--production');
    final isEvening = values.containsKey('--evening');
    final today = values['--today'] as String?;
    if (today != null) {
      dayOf('--today', today);
      if (isReal) {
        complain('--today is for demos only');
        return 2;
      }
    }
    // The verdict comes after this wait, which can take hours.
    if (isReal && !isEvening && home.ledger.keyUsable) await waitForScreen();
    final check = LockCheck(
      demoClock(home, today),
      pools,
      isEvening: isEvening,
    );
    final isDue = await check.isDue(wait: isReal, pull: ledgerSync.run);
    if (!isDue) return 0;
    if (isReal &&
        isEvening &&
        !await waitForScreen(limit: const Duration(seconds: 10))) {
      home.warn('no X server, so the evening lock was not shown');
      return EveningExit.noX;
    }
    return await showLock((isReal: isReal, isEvening: isEvening, today: today));
  }
}
