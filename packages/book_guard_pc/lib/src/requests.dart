/// The requests of the app: a file comes in over WebDAV, and its answer goes
/// out as a file of the same name.
///
/// None of them goes past the grader, and the command line can do all of them.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/error_log.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:python_compat/python_compat.dart';

// It becomes the name of a file, so nothing in it may lead out of the folder.
final _id = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

// What later requests are about. The names are random, so a summary could come
// before the session that it is for.
const _first = {'ebook_session'};

/// The requests that only the grade unit answers.
const gradedRequests = {'summary'};

/// A handler cannot answer yet: the request stays for the next pass.
class Deferred implements Exception {
  /// Creates it.
  const new(this.message);

  /// What it waits for.
  final String message;

  @override
  String toString() => message;
}

/// Answers one request.
typedef Handler = Future<Response> Function(Map<String, Object?> request);

typedef _Request = ({File file, Map<String, Object?>? fields, String type});

/// Answers them.
extension Requests on BookHome {
  /// The kinds of the requests that wait; `''` for a broken one.
  Set<String> get pendingKinds => {for (final one in _pending()) one.type};

  /// Answers each that [wanted] names, and gives their number.
  ///
  /// One that needs a model that is out, or a photo that is not read yet, stays
  /// and is tried again: the app goes on asking.
  Future<int> answerRequests(
    Map<String, Handler> handlers,
    bool Function(String type) wanted,
  ) async {
    final all = [
      for (final one in _pending())
        if (wanted(one.type)) one,
    ];
    var answered = 0;
    for (final one in [
      ...all.where((one) => _first.contains(one.type)),
      ...all.where((one) => !_first.contains(one.type)),
    ]) {
      final (:file, :fields, :type) = one;
      final name = file.uri.pathSegments.last;
      final id = pythonStrOf(fields?['id'] ?? '');
      if (fields == null || !_id.hasMatch(id) || '$id.json' != name) {
        warn('dropping the malformed request $name');
        file.deleteSync();
        continue;
      }
      final Response response;
      try {
        response = await _answer(handlers[type], fields);
      } on ModelUnavailable catch (error) {
        warn('request $id waits: $error');
        continue;
      } on Deferred catch (error) {
        warn('request $id waits: $error');
        continue;
      }
      warn('request $id ($type): ${response.code}');
      writeJson(File('$responses/$id.json'), response.toRow(id), indent: 1);
      if (file.existsSync()) file.deleteSync();
      answered++;
    }
    return answered;
  }

  Future<Response> _answer(
    Handler? handler,
    Map<String, Object?> fields,
  ) async {
    if (handler == null) return Response.no('unknown_type');
    void failed(Object error) {
      warn('request ${fields['id']} failed: $error');
      logError('request', '$error', {
        'request': fields['id'],
        'type': fields['type'],
      });
    }

    try {
      return await handler(fields);
    } on FileSystemException catch (error) {
      failed(error);
    } on FormatException catch (error) {
      failed(error);
    }
    return Response.no('error');
  }

  List<_Request> _pending() {
    final folder = Directory(requests);
    if (!folder.existsSync()) return const [];
    final files = [
      for (final file in folder.listSync())
        if (file is File && file.path.endsWith('.json')) file,
    ]..sort((one, other) => one.path.compareTo(other.path));
    return [
      for (final file in files)
        if (_read(file) case final fields)
          (
            file: file,
            fields: fields,
            type: pythonStrOf(fields?['type'] ?? ''),
          ),
    ];
  }

  Map<String, Object?>? _read(File file) {
    try {
      final raw = pythonJsonDecodeBytes(file.readAsBytesSync());
      return raw is Map<String, Object?> ? raw : null;
    } on Exception catch (error) {
      warn('unreadable request ${file.path} ($error)');
      return null;
    }
  }
}
