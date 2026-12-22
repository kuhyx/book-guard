/// The app's [LocalStore] in the visitor's browser, so a reload keeps it all.
library;

import 'dart:typed_data';

import 'package:book_guard_app/src/local_store.dart';
import 'package:idb_shim/idb.dart';

/// [LocalStore] over IndexedDB.
class IdbStore implements LocalStore {
  new _(this._db);

  static const _files = 'files';

  final Database _db;

  /// Opens [name] in [factory].
  static Future<IdbStore> open(IdbFactory factory, String name) async =>
      IdbStore._(
        await factory.open(
          name,
          version: 1,
          onUpgradeNeeded: (e) => e.database.createObjectStore(_files),
        ),
      );

  Future<T> _run<T>(String mode, Future<T> Function(ObjectStore s) op) async {
    final txn = _db.transaction(_files, mode);
    final result = await op(txn.objectStore(_files));
    await txn.completed;
    return result;
  }

  @override
  Future<Uint8List?> read(String name) async {
    final value = await _run(idbModeReadOnly, (s) => s.getObject(name));
    return value == null
        ? null
        : Uint8List.fromList((value as List).cast<int>());
  }

  @override
  Future<void> write(String name, Uint8List bytes) =>
      _run(idbModeReadWrite, (s) => s.put(bytes, name));

  @override
  Future<void> delete(String name) =>
      _run(idbModeReadWrite, (s) => s.delete(name));

  @override
  Future<List<String>> list(String prefix) async {
    final keys = await _run(idbModeReadOnly, (s) => s.getAllKeys());
    return [
      for (final k in keys)
        if ('$k'.startsWith(prefix)) '$k',
    ]..sort();
  }
}
