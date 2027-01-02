/// Whether the lock has to come now. The program asks before it starts the
/// window, and the window asks again when its turn comes and after each change.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/bonus.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:earned_time/earned_time.dart';
import 'package:gatelock/gatelock.dart';

/// The rank of the lock in the evening: below the workout lock, and with the
/// tutor.
const eveningRank = 150;

/// The files of [home] at the end of [day], for a demo; null is now.
BookHome demoClock(BookHome home, String? day) {
  final at = day == null ? null : parseDay(day);
  return at == null
      ? home
      : home.at(DateTime(at.year, at.month, at.day, 23, 59));
}

/// The checks of the lock over the reading of one home.
class LockCheck {
  /// With [isEvening] the lock asks for the bonus of today, not for the pace of
  /// the month.
  const new(this.home, this.pools, {required this.isEvening});

  /// The files and the clock.
  final BookHome home;

  /// The free, sick and focus days.
  final DayPools pools;

  /// Whether it is the lock of the evening chain.
  final bool isEvening;

  /// Whether the bonus of today is paid; null if nobody can tell, and then it
  /// counts as unpaid.
  bool? get _isPaid {
    final earned = EarnedTime(focus: (_) => null, log: home.warn);
    final paid = earned.doneToday(
      reading,
      home.ledger.file,
      home.keyFile,
      now: home.clock(),
    );
    if (paid == null) {
      home.warn('the ledger or the key cannot be read, so the bonus is unpaid');
    }
    return paid;
  }

  /// The state now, and whether it lets the PC go. The app gets the state too.
  Future<({Snapshot snap, bool isOpen})> look() async {
    final snap = await home.snapshot(pools);
    await home.publish(snap);
    final isOpen = isEvening ? _isPaid ?? false : !snap.verdict.locked;
    return (snap: snap, isOpen: isOpen);
  }

  /// Whether the lock has to come. [wait] gives a morning that is still on its
  /// way the time to arrive; [pull] gets the pages of the other PCs.
  Future<bool> isDue({
    required bool wait,
    required Future<Object?> Function() pull,
  }) async {
    final canSign = home.ledger.keyUsable;
    if (!canSign) {
      home.warn('the key ${home.keyFile.path} cannot be read');
      // By day no row counts then, so a lock could never open.
      if (!isEvening) return false;
    }
    if (!isEvening) await pull();
    if (canSign) await home.autoGrant(pools);
    final (:snap, :isOpen) = await look();
    if (isOpen) {
      home.warn(
        isEvening
            ? 'not locking: the bonus of today is paid'
            : 'not locking: ${snap.verdict.reason}',
      );
      return false;
    }
    final hold = isEvening ? null : await _hold(wait: wait);
    if (hold != null) {
      home.warn('not locking yet: ${snap.verdict.reason}; $hold');
      return false;
    }
    home.warn(
      isEvening
          ? 'locking: the bonus of today is unpaid'
          : 'locking: ${snap.verdict.reason}',
    );
    return true;
  }

  /// What keeps the lock away for now: a morning that was done in time, or the
  /// night lock of this evening. After that one a session that is done could
  /// not be sent any more.
  Future<String?> _hold({required bool wait}) async {
    final morning = await morningSkip(
      wait: wait,
      file: home.morningSession,
      integrity: LogIntegrity(keyFile: home.keyFile, warn: home.warn),
      clock: home.clock,
      warn: home.warn,
    );
    if (morning != null) return '$morning';
    final night = eveningLockdownToday(
      stamp: home.nightLockdown,
      now: home.clock(),
      warn: home.warn,
    );
    if (night == null) return null;
    final time = '$night'.substring(11, 16);
    return 'the night lock came already, at $time';
  }
}
