/// Whether an upload still writes a file.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:gatelock/gatelock.dart';

@Native<Int Function(Pointer<Uint8>, Int)>(symbol: 'open', isLeaf: true)
external int _open(Pointer<Uint8> path, int flags);

@Native<Int Function(Int, Int, VarArgs<(Int,)>)>(symbol: 'fcntl', isLeaf: true)
external int _fcntl(int file, int command, int value);

@Native<Int Function(Int)>(symbol: 'close', isLeaf: true)
external int _close(int file);

@Native<Pointer<Void> Function(Size)>(symbol: 'malloc', isLeaf: true)
external Pointer<Void> _malloc(int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'free', isLeaf: true)
external void _free(Pointer<Void> memory);

@Native<Pointer<Int> Function()>(symbol: '__errno_location', isLeaf: true)
external Pointer<Int> _errno();

const _tryAgain = 11;
const _closeOnExec = 0x80000;
const _setSignal = 10;
const _setLease = 1024;
const _readLease = 0;
const _urgent = 23;

/// Whether any process has [file] open for writing.
///
/// Asks the kernel, not the clock: it gives no read lease on a file that a
/// writer holds open. So an upload that stands still counts as well, and a
/// finished one is free at once. Where no lease can be had, for a file that
/// is gone or on another file system, the answer is no.
bool beingWritten(File file, {GateLog warn = warnOnStderr}) {
  final bytes = [...utf8.encode(file.path), 0];
  final path = _malloc(bytes.length).cast<Uint8>();
  path.asTypedList(bytes.length).setAll(0, bytes);
  final handle = _open(path, _closeOnExec);
  _free(path.cast());
  if (handle < 0) {
    warn('cannot tell if ${file.path} is still uploading: it cannot be opened');
    return false;
  }
  try {
    // A writer that opens the file now makes the kernel send a signal to who
    // holds the lease. Its default, SIGIO, would end this process.
    _fcntl(handle, _setSignal, _urgent);
    if (_fcntl(handle, _setLease, _readLease) == 0) return false;
    if (_errno().value == _tryAgain) return true;
    // Dart may have changed errno in between, so look who has it open.
    return _hasWriter(file.resolveSymbolicLinksSync());
  } on FileSystemException catch (error) {
    warn('cannot tell if ${file.path} is still uploading ($error)');
    return false;
  } finally {
    _close(handle);
  }
}

bool _hasWriter(String path) {
  for (final process in Directory('/proc').listSync()) {
    if (int.tryParse(process.path.split('/').last) == null) continue;
    try {
      for (final link in Directory('${process.path}/fd').listSync()) {
        if (link is! Link || link.targetSync() != path) continue;
        final info = link.path.replaceFirst('/fd/', '/fdinfo/');
        final flags = RegExp(
          r'^flags:\s*([0-7]+)',
          multiLine: true,
        ).firstMatch(File(info).readAsStringSync());
        if (int.parse(flags?[1] ?? '0', radix: 8) & 3 != 0) return true;
      }
    } on FileSystemException {
      // Another user's process, or one that ended meanwhile.
      continue;
    }
  }
  return false;
}
