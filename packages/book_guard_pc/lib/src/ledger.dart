/// The signed ledger that only grows: the only state that carries value.
///
/// The rows and the key are those of the other guards, so screen-locker and
/// steam-backlog-enforcer check a reading credit as they check their own.
/// What each kind of row means is in `book_guard/_ledger.py`.
library;

import 'dart:io';

import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';

/// The kinds of rows.
abstract final class Kind {
  /// A registered book.
  static const book = 'book';

  /// A session that passed; its amount is the pages.
  static const credit = 'credit';

  /// A session that failed.
  static const reject = 'reject';

  /// A day whose lock was forgiven.
  static const escape = 'escape';

  /// Cancels the escape of its day.
  static const escapeUndone = 'unescape';

  /// Pages off the number of one day; the days left owe them.
  static const ease = 'ease';

  /// How far a day was read; no decision here reads it.
  static const progress = 'progress';
}

/// One row.
class Entry {
  /// Creates a row; [device] is this PC if none is given.
  new({
    required this.id,
    required this.kind,
    required this.day,
    this.amount = 0,
    this.detail = const {},
    this.createdAt = '',
    String? device,
  }) : device = device ?? Platform.localHostname;

  /// Its name, used once in the ledger.
  final String id;

  /// One of [Kind].
  final String kind;

  /// The day it counts for, as `2026-10-01`.
  final String day;

  /// Pages, or 0.
  final int amount;

  /// The rest, all as text.
  final Map<String, String> detail;

  /// When it was made, in ISO form.
  final String createdAt;

  /// The PC that made it.
  final String device;

  /// What the signature covers, in the order of the Python twin.
  Map<String, Object?> payload() => {
    'entry_id': id,
    'kind': kind,
    'day': day,
    'created_at': createdAt,
    'amount': amount,
    'device': device,
    'detail': {...detail},
  };
}

/// The rows with a good signature, in the order of the file.
class Ledger {
  /// Creates a ledger of [entries].
  const new(this.entries);

  /// The rows.
  final List<Entry> entries;

  /// Whether a row has this [id].
  bool has(String id) => entries.any((entry) => entry.id == id);

  /// The rows of one [kind], oldest first.
  List<Entry> ofKind(String kind) => [
    for (final entry in entries)
      if (entry.kind == kind) entry,
  ];

  /// The credits and rejects by session. The row of a summary that was written
  /// again is `<session>#2`, and stands with the first one.
  Map<String, List<Entry>> verdicts() {
    final found = <String, List<Entry>>{};
    for (final entry in entries) {
      if (entry.kind != Kind.credit && entry.kind != Kind.reject) continue;
      found.putIfAbsent(entry.id.split('#').first, () => []).add(entry);
    }
    return found;
  }

  /// The rows made by [moment]. A row without a readable time stays.
  Ledger asOf(DateTime moment, {GateLog warn = warnOnStderr}) => Ledger([
    for (final entry in entries)
      if (pythonInstantOf(entry.createdAt) case final made?) ...[
        if (!made.isAfter(moment)) entry,
      ] else
        _kept(entry, warn),
  ]);
}

Entry _kept(Entry entry, GateLog warn) {
  warn(
    'ledger row ${entry.id} has no readable created_at '
    '(${entry.createdAt}); kept in the view of that time',
  );
  return entry;
}

/// The ledger on disk, with the key that signs it.
class LedgerFile {
  /// Creates it for [file].
  new(
    this.file,
    File keyFile, {
    this.clock = DateTime.now,
    this.warn = warnOnStderr,
  }) : _key = LogIntegrity(keyFile: keyFile, warn: warn),
       _keyPath = keyFile.path;

  /// Where it is.
  final File file;

  /// The time now.
  final DateTime Function() clock;

  /// Where a warning goes.
  final GateLog warn;

  final LogIntegrity _key;
  final String _keyPath;

  /// Whether a row can be signed; the gate does not run without it.
  bool get keyUsable => _key.sign({'probe': '1'}) != null;

  /// The rows with a good signature.
  ///
  /// Throws a [CorruptFileError] if the file is there and is no ledger.
  Ledger load() => Ledger([for (final row in _rows()) ?_parse(row)]);

  /// Signs and adds [entry]; false if its id is there already. A row with a
  /// bad signature stays as it is: it is evidence.
  bool append(Entry entry) {
    final rows = _rows();
    if (rows.any((row) => row is Map && row['entry_id'] == entry.id)) {
      return false;
    }
    final row = entry.payload();
    if (entry.createdAt.isEmpty) row['created_at'] = isoUtc(clock());
    rows.add(_signed(row));
    _write(rows);
    return true;
  }

  /// Adds the rows that another PC made, and says how many were new.
  ///
  /// A new row goes in before the first one that is newer, as the readers
  /// take the file to be in the order of time.
  int merge(List<Entry> incoming) {
    final rows = _rows();
    final known = {
      for (final row in rows)
        if (row is Map) row['entry_id'],
    };
    final times = [for (final row in rows) _moment(row)];
    final before = rows.length;
    for (final entry in incoming) {
      if (!known.add(entry.id)) continue;
      final row = _signed(entry.payload());
      final made = _moment(row);
      final later = made == null
          ? -1
          : times.indexWhere((at) => at != null && at.isAfter(made));
      final place = later < 0 ? rows.length : later;
      rows.insert(place, row);
      times.insert(place, made);
    }
    if (rows.length > before) _write(rows);
    return rows.length - before;
  }

  List<Object?> _rows() {
    final List<int> bytes;
    try {
      bytes = file.readAsBytesSync();
    } on PathNotFoundException {
      warn('no ledger at ${file.path} yet; treating it as empty');
      return [];
    }
    final raw = pythonJsonDecodeBytes(bytes);
    final rows = raw is Map ? raw['entries'] : null;
    if (rows is! List) {
      throw CorruptFileError('${file.path} has no entries array');
    }
    return [...rows];
  }

  void _write(List<Object?> rows) =>
      writeJson(file, {'version': 1, 'entries': rows}, indent: 1);

  Map<String, Object?> _signed(Map<String, Object?> row) {
    final signature = _key.sign(row);
    if (signature == null) {
      throw FileSystemException(
        'the integrity key is unreadable; refusing to write',
        _keyPath,
      );
    }
    return {...row, 'hmac': signature};
  }

  Entry? _parse(Object? row) {
    if (row is! Map<String, Object?> || !_key.verify(row)) return null;
    const names = ['entry_id', 'kind', 'day', 'created_at', 'device'];
    final amount = _wholeOf(row['amount']);
    final detail = row['detail'];
    if (amount == null ||
        !names.every(row.containsKey) ||
        (pythonTruthOf(detail) && detail is! Map)) {
      warn('ledger row ${row['entry_id']} is malformed; not counted');
      return null;
    }
    return Entry(
      id: pythonStrOf(row['entry_id']),
      kind: pythonStrOf(row['kind']),
      day: pythonStrOf(row['day']),
      amount: amount,
      detail: {
        if (detail is Map)
          for (final MapEntry(:key, :value) in detail.entries)
            pythonStrOf(key): pythonStrOf(value),
      },
      createdAt: pythonStrOf(row['created_at']),
      device: pythonStrOf(row['device']),
    );
  }

  DateTime? _moment(Object? row) {
    final stamp = row is Map ? row['created_at'] : null;
    // A time without a zone is UTC here, not the time of this PC.
    final made = stamp is! String
        ? null
        : pythonInstantOf(_zoned.hasMatch(stamp) ? stamp : '$stamp+00:00') ??
              pythonInstantOf('${stamp}T00:00+00:00');
    if (made == null) {
      warn('ledger row with no readable created_at ($stamp) keeps its place');
    }
    return made;
  }
}

final _zoned = RegExp(r'\d[T ].*(?:[zZ]|[+-]\d\d[:\d.]*)$');

int? _wholeOf(Object? value) => switch (value) {
  final int number => number,
  final bool yes => yes ? 1 : 0,
  final double number when number.isFinite => number.truncate(),
  final String text => int.tryParse(pythonStrip(text), radix: 10),
  _ => null,
};
