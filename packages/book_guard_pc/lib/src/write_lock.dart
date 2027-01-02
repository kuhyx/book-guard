/// One writer at a time, over all processes of book-guard, Python or Dart.
library;

import 'dart:io';

import 'package:gatelock/gatelock.dart';

const _wait = Duration(milliseconds: 50);

/// Runs [work] with the write lock in [folder], and waits for it first.
///
/// The ledger and the photo cache are read, changed and written in one pass,
/// so two passes must not run side by side.
Future<T> exclusive<T>(Directory folder, Future<T> Function() work) async {
  final lock = _open(folder, 'write');
  try {
    while (!lock.tryLock()) {
      await Future<void>.delayed(_wait);
    }
    return await work();
  } finally {
    lock.close();
  }
}

/// Runs [work] if no other [name] run goes on; gives false at once if one
/// does, and leaves the work to it.
Future<bool> tryExclusive(
  Directory folder,
  String name,
  Future<void> Function() work, {
  GateLog warn = warnOnStderr,
}) async {
  final lock = _open(folder, name);
  try {
    if (!lock.tryLock()) {
      warn('$name.lock is held: another $name run is going');
      return false;
    }
    await work();
    return true;
  } finally {
    lock.close();
  }
}

LockableFile _open(Directory folder, String name) {
  folder.createSync(recursive: true);
  final path = '${folder.path}/$name.lock';
  return LockableFile.open(path, create: true) ??
      (throw FileSystemException('cannot open the lock', path));
}
