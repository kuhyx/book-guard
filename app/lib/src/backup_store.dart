import 'package:book_guard_app/src/journal.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:flutter/foundation.dart';

/// A [LocalStore] whose durable part is also kept in a second store on
/// shared storage (the BookGuard folder), which an uninstall does not wipe.
///
/// Reads and lists come from [primary] only. Every write and delete of a
/// mirrored name goes to [primary] first, then to [mirror]; a [mirror]
/// failure is logged and never reaches the caller (a full or unmounted
/// card must not stop a reading session).
///
/// [restore] runs once, before the store is handed out. On a freshly
/// installed [primary] (no [restoredMarker] yet) it copies back every
/// mirrored name [primary] lacks -- the reading position, font size,
/// drafts, unsent outbox items -- and never overwrites a name [primary]
/// already holds; only the two photo journals are joined, as photos may
/// have been taken before the backup was allowed. On later runs it makes [mirror] match [primary]. Writes
/// to [mirror] begin only after that succeeded, so an unreadable backup is
/// never replaced by a new install's empty state.
class MirroredStore implements LocalStore {
  /// Creates a store over [primary], mirrored into [mirror].
  new(this.primary, LocalStore mirror) : mirror = _SafeNames(mirror);

  /// The app's own store; the only one read.
  final LocalStore primary;

  /// The copy that survives an uninstall. Its file names are escaped (see
  /// [_SafeNames]): shared storage refuses `:` (session ids), among others.
  final LocalStore mirror;

  /// Set in [primary] once a restore pass ran on this install.
  static const restoredMarker = 'backup/restored';

  /// The mirror's name for the dufs login (see `LoginStore`).
  static const loginFile = 'login.json';

  bool _ready = false;

  /// Whether [name] is worth keeping across an uninstall.
  ///
  /// Not mirrored: what the PC re-sends (the ebook's text, map and pictures,
  /// the photo copies shown in the failed list) and the error log. The snapshot
  /// is, although the PC re-sends it too: with no network after a reinstall it
  /// alone knows of the open start.
  static bool mirrors(String name) =>
      name != loginFile &&
      name != 'errors.jsonl' &&
      !name.startsWith('backup/') &&
      !name.startsWith('photos/') &&
      // The phone's own feedback and page text: never leave the app.
      !name.startsWith('phone_') &&
      !(name.startsWith('ebook/') &&
          (name.endsWith('.txt') ||
              name.endsWith('.map.json') ||
              name.endsWith('.images.json') ||
              name.endsWith('.jpg')));

  /// The last snapshot's name (`snapshotFile` in snapshot.dart).
  static const snapshotName = 'state.json';

  /// Brings [primary] back from [mirror] on a fresh install and makes the
  /// mirror match afterwards. Never throws.
  Future<void> restore() async {
    try {
      if (await primary.read(restoredMarker) == null) {
        for (final name in await mirror.list('')) {
          if (!mirrors(name)) continue;
          final mine = await primary.read(name);
          if (mine != null && name != Journal.file) continue;
          final kept = await mirror.read(name);
          if (kept == null) continue;
          await primary.write(
            name,
            mine == null ? kept : Journal.joined(kept, mine),
          );
        }
        await primary.write(restoredMarker, Uint8List.fromList(const [1]));
      }
      await _sync();
      _ready = true;
    } on Exception catch (error) {
      debugPrint('book-guard: backup restore failed ($error); not mirroring');
    }
  }

  Future<void> _sync() async {
    final names = [
      for (final name in await primary.list(''))
        if (mirrors(name)) name,
    ];
    for (final name in names) {
      final bytes = await primary.read(name);
      if (bytes == null) continue;
      final kept = await mirror.read(name);
      if (kept == null || !listEquals(kept, bytes)) {
        await mirror.write(name, bytes);
      }
    }
    for (final name in await mirror.list('')) {
      if (mirrors(name) && !names.contains(name)) await mirror.delete(name);
    }
  }

  Future<void> _mirrored(Future<void> Function() action) async {
    if (!_ready) return;
    try {
      await action();
    } on Exception catch (error) {
      debugPrint('book-guard: backup copy failed ($error)');
    }
  }

  @override
  Future<Uint8List?> read(String name) => primary.read(name);

  @override
  Future<List<String>> list(String prefix) => primary.list(prefix);

  @override
  Future<void> write(String name, Uint8List bytes) async {
    // Refetched every 10 s, mostly the same: shared storage is spared that.
    final same =
        name == snapshotName && listEquals(await primary.read(name), bytes);
    await primary.write(name, bytes);
    if (!same && mirrors(name)) {
      await _mirrored(() => mirror.write(name, bytes));
    }
  }

  @override
  Future<void> delete(String name) async {
    await primary.delete(name);
    if (mirrors(name)) await _mirrored(() => mirror.delete(name));
  }
}

/// Makes names safe for shared storage (a `:` in a file name fails there
/// with EPERM, as do `* ? " < > | \\`). Such a character becomes `%` and
/// its two hex digits; `%` itself too, so [list] gives back exactly the
/// names that were written.
class _SafeNames implements LocalStore {
  new(this._inner);

  final LocalStore _inner;

  static final _unsafe = RegExp(r'[%:*?"<>|\\]');
  static final _escaped = RegExp('%([0-9A-F]{2})');

  static String _encode(String name) => name.replaceAllMapped(_unsafe, (m) {
    final hex = m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase();
    return '%${hex.padLeft(2, '0')}';
  });

  static String _decode(String name) => name.replaceAllMapped(
    _escaped,
    (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
  );

  @override
  Future<Uint8List?> read(String name) => _inner.read(_encode(name));

  @override
  Future<void> write(String name, Uint8List bytes) =>
      _inner.write(_encode(name), bytes);

  @override
  Future<void> delete(String name) => _inner.delete(_encode(name));

  @override
  Future<List<String>> list(String prefix) async => [
    for (final name in await _inner.list(_encode(prefix))) _decode(name),
  ];
}
