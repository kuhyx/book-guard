/// Every summary in full. The ledger keeps 1000 signs of each, as the other
/// apps read it too; the library shows what was really written.
///
/// By the name of the verdict, so each rewrite keeps its own text. Not signed,
/// as a text has no value, and nothing is ever taken out.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:python_compat/python_compat.dart';

/// The long copies.
extension Summaries on BookHome {
  /// Each summary by the name of its verdict; empty if they cannot be read.
  Map<String, String> loadSummaries() => _read() ?? const {};

  /// Keeps [summary] for the verdict [id]; the caller holds the write lock.
  ///
  /// It never throws, as the row of the ledger is the record. A file that
  /// cannot be read stays as it is: one summary must not take its place.
  void saveSummary(String id, String summary) {
    final found = _read();
    if (found == null) {
      warn('not keeping the full summary of $id');
      return;
    }
    found[id] = pythonStrip(summary);
    try {
      writeJson(summaries, found, indent: 1);
    } on Exception catch (error) {
      warn('could not keep the full summary of $id: $error');
    }
  }

  Map<String, String>? _read() {
    if (!summaries.existsSync()) return {};
    try {
      final raw = pythonJsonDecodeBytes(summaries.readAsBytesSync());
      if (raw is Map<String, Object?>) {
        return {
          for (final MapEntry(:key, :value) in raw.entries)
            if (value is String) key: value,
        };
      }
      warn('${summaries.path} is not a summaries file');
    } on Exception catch (error) {
      warn('unreadable ${summaries.path} ($error)');
    }
    return null;
  }
}

/// The summary of [row] in full, or what the ledger has of it.
String summaryOf(Entry row, Map<String, String> full) {
  final long = full[row.id] ?? '';
  return long.isEmpty ? row.detail['summary'] ?? '' : long;
}
