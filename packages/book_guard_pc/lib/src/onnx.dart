/// The few calls of ONNX Runtime that the embedding model needs.
///
/// The system's library (`onnxruntime-cpu`). Its interface is a table of
/// functions whose places never change, so the numbers below hold for every
/// later version.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Thing = Pointer<Void>;
typedef _Out = Pointer<Pointer<Void>>;
typedef _Names = Pointer<Pointer<Utf8>>;

final class _Base extends Struct {
  external Pointer<NativeFunction<Pointer<_Thing> Function(Uint32)>> getApi;

  external Pointer<Void> getVersion;
}

const _version = 20;
const _library = 'libonnxruntime.so.1';

const _errorMessage = 2;
const _createEnv = 3;
const _createSession = 7;
const _run = 9;
const _createOptions = 10;
const _setThreads = 24;
const _inputCount = 30;
const _inputName = 36;
const _outputName = 37;
const _createTensor = 49;
const _tensorData = 51;
const _dimensionsCount = 61;
const _dimensions = 62;
const _tensorShape = 65;
const _cpuMemory = 69;
const _defaultAllocator = 78;
const _releaseEnv = 92;
const _releaseStatus = 93;
const _releaseMemory = 94;
const _releaseSession = 95;
const _releaseValue = 96;
const _releaseShape = 99;
const _releaseOptions = 100;

const _warnings = 2;
const _int64 = 7;
const _arena = 1;

/// The runtime is not installed, or it refused something.
class OnnxError implements Exception {
  /// Creates it.
  const new(this.message);

  /// What it said.
  final String message;

  @override
  String toString() => message;
}

/// The numbers that a model gave, row after row, and how they are laid out.
typedef Output = ({Float32List values, List<int> shape});

/// A model, ready to run.
class OnnxModel {
  /// Loads the file at [path].
  factory open(String path, {int threads = 0}) {
    final api = _functions();
    return using((arena) {
      final out = arena<_Thing>();
      _check(
        api,
        api[_createEnv]
            .cast<NativeFunction<_Thing Function(Int, Pointer<Utf8>, _Out)>>()
            .asFunction<_Thing Function(int, Pointer<Utf8>, _Out)>()(
          _warnings,
          'book_guard'.toNativeUtf8(allocator: arena),
          out,
        ),
      );
      final env = out.value;
      _check(
        api,
        api[_createOptions]
            .cast<NativeFunction<_Thing Function(_Out)>>()
            .asFunction<_Thing Function(_Out)>()(out),
      );
      final options = out.value;
      try {
        _check(
          api,
          api[_setThreads]
              .cast<NativeFunction<_Thing Function(_Thing, Int)>>()
              .asFunction<_Thing Function(_Thing, int)>()(options, threads),
        );
        _check(
          api,
          api[_createSession]
              .cast<
                NativeFunction<
                  _Thing Function(_Thing, Pointer<Utf8>, _Thing, _Out)
                >
              >()
              .asFunction<
                _Thing Function(_Thing, Pointer<Utf8>, _Thing, _Out)
              >()(env, path.toNativeUtf8(allocator: arena), options, out),
        );
        return OnnxModel._(api, env, out.value);
      } finally {
        _free(api, _releaseOptions, options);
      }
    });
  }

  new _(this._api, this._env, this._session) {
    using((arena) {
      final out = arena<_Thing>();
      _check(
        _api,
        _api[_defaultAllocator]
            .cast<NativeFunction<_Thing Function(_Out)>>()
            .asFunction<_Thing Function(_Out)>()(out),
      );
      final allocator = out.value;
      final count = arena<Size>();
      _check(
        _api,
        _api[_inputCount]
            .cast<NativeFunction<_Thing Function(_Thing, Pointer<Size>)>>()
            .asFunction<_Thing Function(_Thing, Pointer<Size>)>()(
          _session,
          count,
        ),
      );
      // The allocator keeps each name: a few bytes, for as long as the model.
      Pointer<Utf8> name(int which, int at) {
        _check(
          _api,
          _api[which]
              .cast<
                NativeFunction<_Thing Function(_Thing, Size, _Thing, _Out)>
              >()
              .asFunction<_Thing Function(_Thing, int, _Thing, _Out)>()(
            _session,
            at,
            allocator,
            out,
          ),
        );
        return out.value.cast();
      }

      _inputs = [for (var at = 0; at < count.value; at++) name(_inputName, at)];
      _output = name(_outputName, 0);
    });
  }

  final Pointer<_Thing> _api;
  final _Thing _env;
  final _Thing _session;
  late final List<Pointer<Utf8>> _inputs;
  late final Pointer<Utf8> _output;

  /// What the inputs are called.
  List<String> get inputs => [for (final one in _inputs) one.toDartString()];

  /// Runs the model on tables of [shape], one for each of [inputs], and gives
  /// its first output.
  Output run(List<Int64List> tables, List<int> shape) => using((arena) {
    final out = arena<_Thing>();
    _check(
      _api,
      _api[_cpuMemory]
          .cast<NativeFunction<_Thing Function(Int, Int, _Out)>>()
          .asFunction<_Thing Function(int, int, _Out)>()(_arena, 0, out),
    );
    final memory = out.value;
    arena.using(memory, (it) => _free(_api, _releaseMemory, it));
    final values = arena<_Thing>(tables.length);
    for (final (at, table) in tables.indexed) {
      values[at] = _tensor(arena, memory, table, shape);
      arena.using(values[at], (it) => _free(_api, _releaseValue, it));
    }
    final names = arena<Pointer<Utf8>>(tables.length);
    for (final (at, name) in _inputs.indexed) {
      names[at] = name;
    }
    final wanted = arena<Pointer<Utf8>>()..value = _output;
    out.value = nullptr;
    _check(
      _api,
      _api[_run]
          .cast<
            NativeFunction<
              _Thing Function(
                _Thing,
                _Thing,
                _Names,
                _Out,
                Size,
                _Names,
                Size,
                _Out,
              )
            >
          >()
          .asFunction<
            _Thing Function(
              _Thing,
              _Thing,
              _Names,
              _Out,
              int,
              _Names,
              int,
              _Out,
            )
          >()(_session, nullptr, names, values, tables.length, wanted, 1, out),
    );
    final answer = out.value;
    arena.using(answer, (it) => _free(_api, _releaseValue, it));
    final size = _shapeOf(arena, answer);
    final data = arena<Pointer<Float>>();
    _check(
      _api,
      _api[_tensorData]
          .cast<
            NativeFunction<_Thing Function(_Thing, Pointer<Pointer<Float>>)>
          >()
          .asFunction<_Thing Function(_Thing, Pointer<Pointer<Float>>)>()(
        answer,
        data,
      ),
    );
    final length = size.fold(1, (all, one) => all * one);
    return (
      values: Float32List.fromList(data.value.asTypedList(length)),
      shape: size,
    );
  });

  /// Frees it.
  void close() {
    _free(_api, _releaseSession, _session);
    _free(_api, _releaseEnv, _env);
  }

  _Thing _tensor(Arena arena, _Thing memory, Int64List table, List<int> shape) {
    final data = arena<Int64>(table.length);
    data.asTypedList(table.length).setAll(0, table);
    final sides = arena<Int64>(shape.length);
    sides.asTypedList(shape.length).setAll(0, shape);
    final out = arena<_Thing>();
    _check(
      _api,
      _api[_createTensor]
          .cast<
            NativeFunction<
              _Thing Function(
                _Thing,
                Pointer<Int64>,
                Size,
                Pointer<Int64>,
                Size,
                Int,
                _Out,
              )
            >
          >()
          .asFunction<
            _Thing Function(
              _Thing,
              Pointer<Int64>,
              int,
              Pointer<Int64>,
              int,
              int,
              _Out,
            )
          >()(
        memory,
        data,
        table.length * sizeOf<Int64>(),
        sides,
        shape.length,
        _int64,
        out,
      ),
    );
    return out.value;
  }

  List<int> _shapeOf(Arena arena, _Thing value) {
    final out = arena<_Thing>();
    _check(
      _api,
      _api[_tensorShape]
          .cast<NativeFunction<_Thing Function(_Thing, _Out)>>()
          .asFunction<_Thing Function(_Thing, _Out)>()(value, out),
    );
    final shape = out.value;
    arena.using(shape, (it) => _free(_api, _releaseShape, it));
    final count = arena<Size>();
    _check(
      _api,
      _api[_dimensionsCount]
          .cast<NativeFunction<_Thing Function(_Thing, Pointer<Size>)>>()
          .asFunction<_Thing Function(_Thing, Pointer<Size>)>()(shape, count),
    );
    final sides = arena<Int64>(count.value);
    _check(
      _api,
      _api[_dimensions]
          .cast<NativeFunction<_Thing Function(_Thing, Pointer<Int64>, Size)>>()
          .asFunction<_Thing Function(_Thing, Pointer<Int64>, int)>()(
        shape,
        sides,
        count.value,
      ),
    );
    return sides.asTypedList(count.value).toList();
  }
}

Pointer<_Thing> _functions() {
  final DynamicLibrary library;
  try {
    library = DynamicLibrary.open(_library);
  } on Object {
    throw const OnnxError(
      'no $_library: install onnxruntime-cpu (install.sh does it)',
    );
  }
  final base = library
      .lookupFunction<Pointer<_Base> Function(), Pointer<_Base> Function()>(
        'OrtGetApiBase',
      )()
      .ref;
  final table = base.getApi.asFunction<Pointer<_Thing> Function(int)>()(
    _version,
  );
  if (table == nullptr) throw const OnnxError('$_library is too old');
  return table;
}

void _check(Pointer<_Thing> api, _Thing status) {
  if (status == nullptr) return;
  final said = api[_errorMessage]
      .cast<NativeFunction<Pointer<Utf8> Function(_Thing)>>()
      .asFunction<Pointer<Utf8> Function(_Thing)>()(status)
      .toDartString();
  _free(api, _releaseStatus, status);
  throw OnnxError(said);
}

void _free(Pointer<_Thing> api, int which, _Thing what) => api[which]
    .cast<NativeFunction<Void Function(_Thing)>>()
    .asFunction<void Function(_Thing)>()(what);
