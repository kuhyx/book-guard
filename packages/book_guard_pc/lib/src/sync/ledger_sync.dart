/// The ledger on every PC: pushed to Firebase, and merged from it.
///
/// Each PC pushes its good rows and takes those of the others, and signs them
/// with its own key: the trust is in the channel, which is sealed with the
/// shared passphrase. A sync never decides the lock: a failure is a warning,
/// and the gate then judges the local file. A sandbox never syncs.
library;

import 'dart:async';
import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/sync/records.dart';
import 'package:book_guard_pc/src/sync/session.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:crdt_sync/crdt_sync.dart';
import 'package:crdt_sync/crdt_sync_io.dart';

/// Where no log ever was; the sealed ones are in `devices-e2e`.
const _prefix = 'book-guard-sync/devices';

/// What one sync did. Only a failure is not [ok]: a PC that does not sync on
/// purpose is fine as it is.
typedef SyncResult = ({bool ok, int merged, String reason});

/// Syncs the ledger of one home.
class LedgerSync {
  /// Creates it. Without [open] it signs in with [session].
  new(
    this.home,
    this.session, {
    required this.isSandbox,
    this._open,
    this.params = Argon2Params.recommended,
  });

  /// The files.
  final BookHome home;

  /// The sign-in.
  final SyncSession session;

  /// Whether the files are those of a demo or a test.
  final bool isSandbox;

  /// What the key of a new store costs to make.
  final Argon2Params params;

  final Future<RemoteStore> Function()? _open;

  File get _seen => File('${home.data}/sync_state.json');

  /// Pushes the rows of this PC and takes those of the others. Never throws
  /// for a store that is down, a bad file or a bad passphrase.
  Future<SyncResult> run() async {
    if (_open == null) {
      if (isSandbox) return _off('a BOOK_GUARD_ROOT sandbox never syncs');
      if (!session.settings.existsSync()) {
        return _off('no ${session.settings.path}: this PC does not sync');
      }
    }
    try {
      final raw = await (_open ?? session.connect)();
      try {
        return await _sync(raw);
      } finally {
        raw.close();
      }
    } on RemoteSyncError catch (error) {
      return _failed(error.message);
    } on ConfigException catch (error) {
      return _failed(error.message);
    } on IOException catch (error) {
      return _failed('$error');
    } on TimeoutException catch (error) {
      return _failed('$error');
    } on FormatException catch (error) {
      return _failed(error.message);
    }
  }

  static SyncResult _off(String reason) =>
      (ok: true, merged: 0, reason: reason);

  SyncResult _failed(String why) {
    home.warn('ledger sync failed, the local file decides: $why');
    return (ok: false, merged: 0, reason: 'sync failed: $why');
  }

  Future<SyncResult> _sync(RemoteStore raw) async {
    final local = await exclusive(
      home.dataFolder,
      () async => recordsOf(home.ledger.load(), home.warn),
    );
    final folder = Directory('${home.data}/e2e');
    final state = await openEncryptedStore(
      store: raw,
      oldPrefix: _prefix,
      readPassphrase: () async => session.passphrase,
      params: params,
      keyCache: fileE2eKeyCache(folder, _prefix),
      copyMemo: fileE2eCopyMemo(folder, _prefix),
    );
    if (state is! E2eReady) {
      return _failed(switch (state) {
        E2eLocked(reason: E2eLockReason.needsPassphrase) =>
          'no crdt-sync passphrase on this PC',
        E2eLocked(reason: E2eLockReason.wrongKey) => 'wrong sync passphrase',
        _ => 'the header of the sealed store is unusable',
      });
    }
    final layout = E2eLayout.of(_prefix);
    final me = await loadDeviceIdentity(File('${home.data}/.device_id'));
    final merged = await syncLog(
      client: state.store,
      deviceId: me.deviceId,
      pathPrefix: layout.prefix,
      localLog: local,
      encode: encodeLog,
      decode: decodeLog,
      filename: 'ledger.json',
      commitMessage: 'book-guard: update ledger',
      stateStore: PersistedSyncStateStore(FileLogPersistence(_seen)),
      revsPath: layout.revsPath,
      onPeerSkipped: (id, error) =>
          home.warn('the rows of $id were not read: $error'),
    );
    final added = await _take(merged);
    if (added > 0) home.warn('ledger sync: $added rows from other PCs');
    return (
      ok: true,
      merged: added,
      reason: 'pushed ${local.length} rows, took $added',
    );
  }

  /// Puts in the merged rows that the file lacks.
  Future<int> _take(Log merged) async {
    try {
      return await exclusive(
        home.dataFolder,
        () async => home.ledger.merge(entriesOf(merged, home.warn)),
      );
    } on FileSystemException {
      // The other PCs are marked as read, and would not be asked again until
      // they change.
      home.warn('the rows of the other PCs were not written; asking again');
      if (_seen.existsSync()) _seen.deleteSync();
      rethrow;
    }
  }
}
