/// Starts the program that locks the screen, and waits for it.
library;

import 'dart:io';

/// What the window gets: a demo takes no input from other programs.
typedef LockFlags = ({bool isReal, bool isEvening, String? today});

/// Shows the lock until it is over, and gives its exit code.
typedef ShowLock = Future<int> Function(LockFlags flags);

/// The arguments for [flags]; the window reads them again.
List<String> lockArguments(LockFlags flags) => [
  if (flags.isReal) '--production',
  if (flags.isEvening) '--evening',
  if (flags.today case final day?) ...['--today', day],
];

/// The lock is a program of its own, next to this one, as it needs Flutter and
/// the other commands do not.
Future<int> startLock(LockFlags flags) async {
  final folder = File(Platform.resolvedExecutable).parent.path;
  final lock = await Process.start(
    '$folder/gate/book_guard_gate',
    lockArguments(flags),
    mode: ProcessStartMode.inheritStdio,
  );
  // Who stops this program stops the lock: it must not stay there alone.
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen(lock.kill),
  ];
  final code = await lock.exitCode;
  for (final signal in signals) {
    await signal.cancel();
  }
  // A signal gives a negative code, and `exit` keeps only the low byte.
  return code < 0 ? 128 - code : code;
}
