/// Ledger rows as records of the sync, and back.
///
/// One record a row, named as the row. Its one field is the signed part of
/// the row as JSON, without the signature: each PC signs with its own key. The
/// clock comes from the row, never from now, so a ledger that did not change
/// is pushed as the same text.
library;

import 'package:book_guard_pc/src/ledger.dart';
import 'package:crdt_sync/crdt_sync.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';

const _field = 'entry';

/// Every row of [ledger] as one record.
Log recordsOf(Ledger ledger, GateLog warn) => {
  for (final entry in ledger.entries)
    entry.id: Record(
      id: entry.id,
      fields: {
        _field: (
          pythonJsonEncode(entry.payload(), sortKeys: true),
          _clockOf(entry, warn),
        ),
      },
    ),
};

Hlc _clockOf(Entry entry, GateLog warn) {
  final made = pythonInstantOf(entry.createdAt);
  if (made == null) {
    warn(
      'ledger row ${entry.id} has no readable created_at '
      '(${entry.createdAt}); synced at 1970',
    );
  }
  // Python multiplies a float here; both must make the same clock.
  final millis = made == null
      ? 0
      : (made.microsecondsSinceEpoch / 1e6 * 1000).toInt();
  return Hlc(wallTimeMs: millis, counter: 0, nodeId: entry.device);
}

/// The rows that [log] holds; a record that is no row is named and left out.
List<Entry> entriesOf(Log log, GateLog warn) {
  final found = <Entry>[];
  for (final record in log.values) {
    final field = record.fields[_field];
    if (record.deleted || field == null) {
      // The ledger only grows, and no PC deletes a row.
      warn('sync record ${record.id} is deleted or has no row; left out');
      continue;
    }
    try {
      found.add(_entryOf(pythonJsonDecode('${field.$1}')));
    } on FormatException catch (error) {
      warn('sync record ${record.id} left out: ${error.message}');
    }
  }
  return found;
}

Entry _entryOf(Object? raw) {
  if (raw case {
    'entry_id': final Object id,
    'kind': final Object kind,
    'day': final Object day,
    'amount': final int amount,
    'detail': final Map<String, Object?> detail,
    'created_at': final Object createdAt,
    'device': final Object device,
  }) {
    return Entry(
      id: pythonStrOf(id),
      kind: pythonStrOf(kind),
      day: pythonStrOf(day),
      amount: amount,
      detail: {
        for (final MapEntry(:key, :value) in detail.entries)
          key: pythonStrOf(value),
      },
      createdAt: pythonStrOf(createdAt),
      device: pythonStrOf(device),
    );
  }
  throw const FormatException('not a ledger row');
}

/// [log] as the text for the other PCs, the same as Python writes.
String encodeLog(Log log) => pythonJsonEncode({
  for (final MapEntry(:key, :value) in log.entries) key: value.toJson(),
});

/// The records in [text]. Throws a [FormatException] if it holds none.
Log decodeLog(String text) {
  final raw = pythonJsonDecode(text);
  if (raw is! Map<String, Object?>) {
    throw const FormatException('not a JSON object');
  }
  return {
    for (final MapEntry(:key, :value) in raw.entries)
      key: Record.fromJson(value! as Map<String, Object?>),
  };
}
