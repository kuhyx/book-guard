/// The few calls of SQLite that the book index needs.
///
/// The system's library, by hand: the package for it builds its own copy with
/// a hook, and `dart compile exe` runs no hooks.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Db = Pointer<Void>;
typedef _Row = Pointer<Void>;

const _ok = 0;
const _hasRow = 100;
const _done = 101;
const _copyIt = -1;

final DynamicLibrary _library = DynamicLibrary.open('libsqlite3.so.0');

final int Function(Pointer<Utf8>, Pointer<_Db>) _open = _library
    .lookupFunction<
      Int Function(Pointer<Utf8>, Pointer<_Db>),
      int Function(Pointer<Utf8>, Pointer<_Db>)
    >('sqlite3_open');
final int Function(_Db) _close = _library
    .lookupFunction<Int Function(_Db), int Function(_Db)>('sqlite3_close');
final Pointer<Utf8> Function(_Db) _message = _library
    .lookupFunction<Pointer<Utf8> Function(_Db), Pointer<Utf8> Function(_Db)>(
      'sqlite3_errmsg',
    );
final int Function(_Db, Pointer<Utf8>, int, Pointer<_Row>, Pointer<Void>)
_prepare = _library
    .lookupFunction<
      Int Function(_Db, Pointer<Utf8>, Int, Pointer<_Row>, Pointer<Void>),
      int Function(_Db, Pointer<Utf8>, int, Pointer<_Row>, Pointer<Void>)
    >('sqlite3_prepare_v2');
final int Function(_Row) _step = _library
    .lookupFunction<Int Function(_Row), int Function(_Row)>('sqlite3_step');
final int Function(_Row) _finalize = _library
    .lookupFunction<Int Function(_Row), int Function(_Row)>('sqlite3_finalize');
final int Function(_Row, int, int) _bindInt = _library
    .lookupFunction<
      Int Function(_Row, Int, Int64),
      int Function(_Row, int, int)
    >('sqlite3_bind_int64');
final int Function(_Row, int, Pointer<Uint8>, int, Pointer<Void>) _bindText =
    _library.lookupFunction<
      Int Function(_Row, Int, Pointer<Uint8>, Int, Pointer<Void>),
      int Function(_Row, int, Pointer<Uint8>, int, Pointer<Void>)
    >('sqlite3_bind_text');
final int Function(_Row, int, Pointer<Uint8>, int, Pointer<Void>) _bindBlob =
    _library.lookupFunction<
      Int Function(_Row, Int, Pointer<Uint8>, Int, Pointer<Void>),
      int Function(_Row, int, Pointer<Uint8>, int, Pointer<Void>)
    >('sqlite3_bind_blob');
final int Function(_Row) _width = _library
    .lookupFunction<Int Function(_Row), int Function(_Row)>(
      'sqlite3_column_count',
    );
final int Function(_Row, int) _kind = _library
    .lookupFunction<Int Function(_Row, Int), int Function(_Row, int)>(
      'sqlite3_column_type',
    );
final int Function(_Row, int) _integer = _library
    .lookupFunction<Int64 Function(_Row, Int), int Function(_Row, int)>(
      'sqlite3_column_int64',
    );
final double Function(_Row, int) _number = _library
    .lookupFunction<Double Function(_Row, Int), double Function(_Row, int)>(
      'sqlite3_column_double',
    );
final Pointer<Uint8> Function(_Row, int) _blob = _library
    .lookupFunction<
      Pointer<Uint8> Function(_Row, Int),
      Pointer<Uint8> Function(_Row, int)
    >('sqlite3_column_blob');
final int Function(_Row, int) _size = _library
    .lookupFunction<Int Function(_Row, Int), int Function(_Row, int)>(
      'sqlite3_column_bytes',
    );

/// SQLite refused something.
class SqliteError implements Exception {
  /// Creates it.
  const new(this.message);

  /// What it said.
  final String message;

  @override
  String toString() => message;
}

/// One open database.
class Sqlite {
  /// Opens the file at [path], and makes it if it is not there.
  factory open(String path) => using((arena) {
    final place = arena<_Db>();
    final code = _open(path.toNativeUtf8(allocator: arena), place);
    final made = Sqlite._(place.value);
    if (code == _ok) return made;
    final said = made._said;
    made.close();
    throw SqliteError('$said: $path');
  });

  new _(this._db);

  final _Db _db;

  String get _said => _message(_db).toDartString();

  /// Runs [sql] with [values] for its question marks, and gives the rows.
  ///
  /// A value is an int, a String or bytes.
  List<List<Object?>> run(String sql, [List<Object> values = const []]) =>
      using((arena) {
        final place = arena<_Row>();
        final text = sql.toNativeUtf8(allocator: arena);
        _check(_prepare(_db, text, -1, place, nullptr));
        final row = place.value;
        try {
          for (final (at, value) in values.indexed) {
            _bind(arena, row, at + 1, value);
          }
          final rows = <List<Object?>>[];
          var code = _step(row);
          for (; code == _hasRow; code = _step(row)) {
            rows.add([for (var at = 0; at < _width(row); at++) _cell(row, at)]);
          }
          if (code != _done) throw SqliteError(_said);
          return rows;
        } finally {
          _finalize(row);
        }
      });

  /// Runs [work] as one change: all of it is written, or nothing.
  void atOnce(void Function() work) {
    run('BEGIN');
    try {
      work();
    } on Object {
      run('ROLLBACK');
      rethrow;
    }
    run('COMMIT');
  }

  /// Closes the file.
  void close() => _close(_db);

  void _check(int code) {
    if (code != _ok) throw SqliteError(_said);
  }

  void _bind(Arena arena, _Row row, int at, Object value) {
    if (value is int) return _check(_bindInt(row, at, value));
    final bytes = switch (value) {
      final Uint8List bytes => bytes,
      final String text => utf8.encode(text),
      _ => throw ArgumentError.value(value, 'value', 'not a value of SQLite'),
    };
    // One byte more: SQLite takes the address of nothing for a NULL.
    final copy = arena<Uint8>(bytes.length + 1);
    copy.asTypedList(bytes.length).setAll(0, bytes);
    final owner = Pointer<Void>.fromAddress(_copyIt);
    final bind = value is String ? _bindText : _bindBlob;
    _check(bind(row, at, copy, bytes.length, owner));
  }
}

Object? _cell(_Row row, int at) {
  Uint8List bytes() {
    final from = _blob(row, at);
    return from == nullptr
        ? Uint8List(0)
        : Uint8List.fromList(from.asTypedList(_size(row, at)));
  }

  return switch (_kind(row, at)) {
    1 => _integer(row, at),
    2 => _number(row, at),
    3 => utf8.decode(bytes(), allowMalformed: true),
    4 => bytes(),
    _ => null,
  };
}
