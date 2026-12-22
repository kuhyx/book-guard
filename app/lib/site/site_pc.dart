/// The PC's half of book-guard, in the page: the app talks to it as it talks
/// to the share, and it keeps everything in the visitor's browser.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:book_guard_app/site/grading.dart';
import 'package:book_guard_app/site/sample_data.dart';
import 'package:book_guard_app/site/site_requests.dart';
import 'package:book_guard_app/site/site_state.dart';
import 'package:book_guard_app/src/dav_client.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/pace/rules.dart';

/// A [DavClient] whose share is this object.
class SitePc implements DavClient {
  /// Creates it over [store].
  new(this.store, {this.clock = DateTime.now});

  /// Where the PC's records and the uploaded photos are kept.
  final LocalStore store;

  /// Now.
  final DateTime Function() clock;

  static const _db = 'pc/db';
  static const _file = 'pc/file/';
  final _serial = Serial();
  Map<String, dynamic>? _data;

  @override
  String get baseUrl => '';
  @override
  String get user => '';
  @override
  String get password => '';

  Future<Map<String, dynamic>> _load() async {
    if (_data case final data?) return data;
    final raw = await store.read(_db);
    if (raw != null) {
      return _data = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    }
    _data = sampleDb(clock());
    await _save();
    return _data!;
  }

  Future<void> _save() => store.write(_db, utf8.encode(jsonEncode(_data)));

  /// Runs [change] on the records and saves them.
  Future<T> _change<T>(T Function(Map<String, dynamic> db) change) =>
      _serial.run(() async {
        final result = change(await _load());
        await _save();
        return result;
      });

  /// Replaces everything with the sample, or with nothing.
  Future<void> reset({required bool sample}) => _serial.run(() async {
    for (final name in await store.list('')) {
      await store.delete(name);
    }
    final data = sampleDb(clock());
    if (!sample) {
      data
        ..['books'] = <dynamic>[]
        ..['sessions'] = <dynamic>[]
        ..['current'] = null
        ..['pace_start'] = isoDay(clock()).replaceRange(8, 10, '01');
    }
    _data = data;
    await _save();
  });

  /// Adds a book and makes it the current one.
  Future<void> addBook(String title, String author, int pages) => _change((db) {
    final isbn = 'own-${clock().millisecondsSinceEpoch}';
    (db['books'] as List).add({
      'isbn': isbn,
      'title': title,
      'author': author,
      'pages': pages,
    });
    db['current'] = isbn;
  });

  @override
  Future<String?> getText(String path) async {
    if (path == 'Reading/state.json') {
      return await _change((db) => jsonEncode(stateJson(db, clock())));
    }
    if (path == 'Reading/library.json') {
      return await _change((db) => jsonEncode(libraryJson(db)));
    }
    if (path.startsWith('Reading/responses/')) {
      final id = path.split('/').last;
      return await _change((db) {
        final answer = (db['responses'] as Map)[id];
        return answer == null ? null : jsonEncode(answer);
      });
    }
    final bytes = await getBytes(path);
    return bytes == null ? null : utf8.decode(bytes);
  }

  @override
  Future<Uint8List?> getBytes(String path) async {
    if (path.startsWith('Reading/sessions/')) {
      final id = path.split('/').last;
      return await _change((db) {
        final doc = sessionDoc(db, id);
        return doc == null ? null : utf8.encode(jsonEncode(doc));
      });
    }
    return await store.read('$_file$path');
  }

  @override
  Future<void> delete(String path) async {
    if (path.startsWith('Reading/responses/')) {
      final id = path.split('/').last;
      await _change((db) => (db['responses'] as Map).remove(id));
      return;
    }
    await store.delete('$_file$path');
  }

  @override
  Future<void> put(String path, Uint8List bytes) async {
    if (path.startsWith('Reading/requests/')) {
      final request = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      await _change((db) => handleRequest(db, request));
    } else if (path.startsWith('Reading/inbox/')) {
      await store.write('$_file$path', bytes);
      final name = path.endsWith('.json')
          ? path.substring(0, path.length - 5)
          : path;
      final note = await store.read('$_file$name.json');
      if (note == null || await store.read('$_file$name') == null) return;
      final page = (jsonDecode(utf8.decode(note)) as Map)['page'];
      final sha = photoSha((await store.read('$_file$name'))!);
      if (page is int) {
        await _change(
          (db) => applyPhoto(db, name.split('/').last, page, sha, clock()),
        );
      }
    }
    // Error logs and events have no reader here.
  }

  Future<T> _read<T>(T Function(Map<String, dynamic> db) look) =>
      _serial.run(() async => look(await _load()));

  /// The open reading session's first page and start time, or null.
  Future<({int page, DateTime at})?> openRead() => _read((db) {
    final open = db['open_start'] as Map<String, dynamic>?;
    if (open == null) return null;
    return (
      page: open['page'] as int,
      at: DateTime.parse('${open['taken_at']}'),
    );
  });

  /// Sessions whose summary waits for a verdict, each with its prompt.
  Future<List<({String id, String label, String prompt})>> awaiting() =>
      _read(awaitingGrades);

  /// Records the pasted [verdict] for session [id].
  Future<void> grade(String id, Verdict verdict) => _change((db) {
    final waiting = (db['awaiting'] as Map).remove(id) as Map?;
    if (waiting == null) return;
    for (final s in (db['sessions'] as List).cast<Map<String, dynamic>>()) {
      if (s['id'] != id) continue;
      (s['attempts'] as List).add({
        'passed': verdict.passed,
        'summary': waiting['summary'],
        'feedback': verdict.feedback,
        'missing': verdict.missing,
        'grader': 'your chatbot',
        'graded_at': clock().toIso8601String(),
      });
      if (verdict.passed) s['status'] = 'credited';
    }
    (db['responses'] as Map)['${waiting['request']}'] = {
      'ok': true,
      'code': verdict.passed ? 'passed' : 'failed',
      'passed': verdict.passed,
      'data': {'missing': verdict.missing},
    };
  });
}
