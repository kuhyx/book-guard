/// A shared store in memory.
library;

import 'package:crdt_sync/crdt_sync.dart';

/// Files by path, and the paths in the order of writing.
class MemoryStore implements RemoteStore, BulkMapReader {
  /// The files by path.
  Map<String, String> files = {};

  /// The written paths.
  final List<String> puts = [];

  /// Whether every request fails.
  bool isDown = false;

  Map<String, String> _under(String path) {
    if (isDown) throw RemoteSyncError('store is down');
    return {
      for (final MapEntry(:key, :value) in files.entries)
        if (key.startsWith('$path/')) key.substring(path.length + 1): value,
    };
  }

  @override
  Future<List<String>> listDirectory(String path) async =>
      {for (final name in _under(path).keys) name.split('/').first}.toList();

  @override
  Future<String?> getFileText(String path) async {
    if (isDown) throw RemoteSyncError('store is down');
    return files[path];
  }

  @override
  Future<void> putFileText(
    String path,
    String text, {
    required String message,
  }) async {
    if (isDown) throw RemoteSyncError('store is down');
    puts.add(path);
    files[path] = text;
  }

  @override
  Future<void> deleteFile(String path, {String message = ''}) async =>
      files.remove(path);

  @override
  Future<Map<String, String>> getStringMap(String path) async => {
    for (final MapEntry(:key, :value) in _under(path).entries)
      if (!key.contains('/')) key: value,
  };

  @override
  Future<bool> canAccessRemote() async => !isDown;

  @override
  void close() {}
}
