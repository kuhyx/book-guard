/// What each request of the app does.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_sources.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/corrections.dart';
import 'package:book_guard_pc/src/ebook_reads.dart';
import 'package:book_guard_pc/src/grader.dart';
import 'package:book_guard_pc/src/index_job.dart';
import 'package:book_guard_pc/src/lookup.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/notes.dart';
import 'package:book_guard_pc/src/ocr.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/requests.dart';
import 'package:book_guard_pc/src/reread.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/state_json.dart';
import 'package:book_guard_pc/src/units.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// Whether a book was registered, a line for a person, and whether a catalogue
/// has it.
typedef Registered = ({bool ok, String line, bool known});

/// Answers the requests of one book-guard.
class AppRequests {
  /// Creates it.
  const new(
    this.grader, {
    required this.lookup,
    required this.read,
    required this.kick,
  });

  /// Grades the summaries.
  final Grader grader;

  /// Knows the books.
  final Lookup lookup;

  /// Reads the text of a photo.
  final PageReader read;

  /// Starts a unit.
  final Kick kick;

  BookHome get _home => grader.home;

  /// The handlers by the name of the request.
  Map<String, Handler> get handlers => {
    'register': _register,
    'switch_book': _switchBook,
    'edit_book': _editBook,
    'lookup': _lookup,
    'summary': _summary,
    'box': (request) => _home.boxPhoto(request, read),
    'type_page': (request) => _home.typePage(request, read),
    'session_times': (request) => _home.setTimes(request, grader.pools),
    'retry_book': _retryBook,
    'note': _home.saveNote,
    'ebook_session': _home.recordRead,
  };

  /// Grades every summary that waits, until no new one comes; null if another
  /// run does so. One that waits for a model stays for the next run.
  Future<int?> gradeAll() async {
    var answered = 0;
    final mine = await tryExclusive(_home.dataFolder, 'grade', () async {
      while (true) {
        final more = await _home.answerRequests(
          handlers,
          gradedRequests.contains,
        );
        if (more == 0) break;
        answered += more;
      }
      if (answered == 0) return;
      await _home.publish(await _home.snapshot(grader.pools));
      await kick(Unit.syncing);
    }, warn: _home.warn);
    return mine ? answered : null;
  }

  /// Looks [isbn] up and makes it the book being read.
  ///
  /// One that no catalogue has is registered too, with [title] and [author] if
  /// they are given, so an unknown book never blocks the reading. Only when no
  /// catalogue answers nothing is done.
  Future<Registered> register(
    String isbn, {
    int? pages,
    String title = '',
    String author = '',
  }) async {
    final BookInfo? found;
    try {
      // Before the write lock, as it can take a minute.
      found = await lookup.book(isbn);
    } on SourceUnavailable catch (error) {
      _home.warn('ISBN lookup for $isbn failed: $error');
      return (
        ok: false,
        line: 'No book source reachable ($error); try again later',
        known: false,
      );
    }
    if (found == null && title.isNotEmpty) {
      lookup.remember(
        isbn,
        BookInfo(title: title, author: author, pages: pages, isbn: isbn),
      );
    }
    final book = await exclusive(
      _home.dataFolder,
      () async => _home.register(
        isbn: isbn,
        title: found?.title ?? (title.isEmpty ? 'ISBN $isbn' : title),
        author: found?.author ?? author,
        pages: pages ?? found?.pages,
      ),
    );
    final tail = book.pages == null
        ? '; set the last page of your copy (app, or: book-guard pages N)'
        : ', last page ${book.pages}';
    return (
      ok: true,
      line: 'Now reading: ${book.label}$tail',
      known: found != null,
    );
  }

  /// Goes back to the registered book [isbn], from [at] on; null if there is
  /// none.
  Future<Book?> switchTo(String isbn, {Moment? at}) =>
      exclusive(_home.dataFolder, () async {
        final known = _home.ledger.load().books.any((one) => one.isbn == isbn);
        return known ? _home.switchBook(isbn, at: at) : null;
      });

  Future<Response> _register(Map<String, Object?> request) async {
    final isbn = normaliseIsbn(request['isbn']);
    if (isbn == null) return Response.no('bad_isbn');
    final done = await register(
      isbn,
      pages: _pagesOf(request['pages']),
      title: _text(request['title']),
      author: _text(request['author']),
    );
    _home.warn('register $isbn: ${done.line}');
    return done.ok
        ? Response.ok('registered', data: {'known': done.known})
        : Response.no('offline');
  }

  Future<Response> _switchBook(Map<String, Object?> request) async {
    final isbn = normaliseIsbn(request['isbn']);
    if (isbn == null) return Response.no('bad_isbn');
    final raw = request['at'];
    final at = raw == null ? null : Moment.tryParseZoned(pythonStrOf(raw));
    if (raw != null && at == null) return Response.no('bad_time');
    return await switchTo(isbn, at: at) == null
        ? Response.no('unknown_book')
        : Response.ok('switched');
  }

  Future<Response> _lookup(Map<String, Object?> request) async {
    final isbn = normaliseIsbn(request['isbn']);
    if (isbn == null) return Response.no('bad_isbn');
    final BookInfo? info;
    try {
      info = await lookup.book(isbn);
    } on SourceUnavailable catch (error) {
      _home.warn('lookup of $isbn failed: $error');
      return Response.no('offline');
    }
    if (info == null) return Response.no('unknown_isbn');
    return Response.ok(
      'found',
      data: {
        'isbn': isbn,
        'title': info.title,
        'author': info.author,
        'pages': info.pages,
      },
    );
  }

  // A field that the form did not send keeps its value; an empty page count
  // takes it away.
  Future<Response> _editBook(Map<String, Object?> request) async {
    final rawIsbn = request['isbn'];
    final newIsbn = rawIsbn == null ? null : normaliseIsbn(rawIsbn);
    if (rawIsbn != null && newIsbn == null) return Response.no('bad_isbn');
    final rawPages = request['pages'];
    final pages = _pagesOf(rawPages);
    if (rawPages != null && rawPages != '' && pages == null) {
      return Response.no('bad_pages');
    }
    return await exclusive(_home.dataFolder, () async {
      final book = _home.ledger.load().bookAt(Moment.utc(_home.clock()));
      if (book == null) return Response.no('no_book');
      final isbn = newIsbn ?? book.isbn;
      final title = _text(request['title']);
      await _carryIndex(book.isbn, isbn);
      final edited = _home.register(
        isbn: isbn,
        title: title.isEmpty ? book.title : title,
        author: request.containsKey('author')
            ? _text(request['author'])
            : book.author,
        pages: rawPages == null ? book.pages : pages,
        chapters: switch (request['chapters']) {
          null => book.chapters,
          final List<Object?> rows => normaliseChapters([
            for (final row in rows)
              if (row is Map) [row['start'], row['title']],
          ]),
          _ => const [],
        },
      );
      return Response.ok('saved', data: {'pages': edited.pages});
    });
  }

  // The index of the book goes with its new number. A link and no move: older
  // sessions have the old number, and are graded with the same text.
  Future<void> _carryIndex(String from, String to) async {
    final (source, target) = (_home.bookIndex(from), _home.bookIndex(to));
    if (from == to || !source.existsSync() || target.existsSync()) return;
    final done = await Process.run('ln', [source.path, target.path]);
    if (done.exitCode != 0) {
      throw FileSystemException('cannot link: ${done.stderr}', target.path);
    }
  }

  Future<Response> _summary(Map<String, Object?> request) async {
    final id = pythonStrOf(request['session_id'] ?? '');
    final snap = await _home.snapshot(grader.pools);
    final view = snap.awaitingQuiz
        .where((view) => view.session.id == id)
        .firstOrNull;
    if (view == null) return Response.no('not_waiting');
    final verdict = await grader.quiz(
      view,
      pythonStrOf(request['summary'] ?? ''),
    );
    _home.warn('summary $id: ${verdict.feedback}');
    return Response.ok(
      _codeOf(verdict),
      passed: verdict.passed,
      data: verdict.missing.isEmpty ? null : {'missing': verdict.missing},
    );
  }

  Future<Response> _retryBook(Map<String, Object?> request) async {
    try {
      _home.warn(_home.requeue(_text(request['file'])));
      return Response.ok('requeued');
    } on BookFileError catch (error) {
      _home.warn('retry of ${request['file']} refused: $error');
      return Response.no('bad_file');
    }
  }
}

String _codeOf(Verdict verdict) => verdict.passed
    ? (verdict.ungraded ? 'ungraded' : 'passed')
    : verdict.feedback == alreadyCredited
    ? 'already_credited'
    : 'failed';

String _text(Object? raw) => raw is String ? pythonStrip(raw) : '';

final _digits = RegExp(r'^[0-9]+$');

int? _pagesOf(Object? raw) {
  if (raw is! int && raw is! String) return null;
  final text = pythonStrip('$raw');
  final pages = _digits.hasMatch(text) ? int.tryParse(text) : null;
  return pages == 0 ? null : pages;
}
