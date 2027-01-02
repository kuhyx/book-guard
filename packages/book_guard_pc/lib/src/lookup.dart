/// What the catalogues say about an ISBN, kept and asked rarely.
///
/// The fields come from several of them: the first title, the first author,
/// the first page count. With a title and a page count the answer is final;
/// anything less is asked again after two weeks. One that refuses is left alone
/// for an hour, then for longer. Only answers are kept, never a refusal.
library;

import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/book_sources.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:python_compat/python_compat.dart';

const _askAgain = Duration(days: 14);
const _gap = 2.0;
const _firstBackoff = 3600.0;
const _longestBackoff = 86400.0;

/// Looks books up.
///
/// Its two files carry no value, so it writes them without the write lock: a
/// lookup can take a minute and must not hold that.
class Lookup {
  /// Creates it.
  const new(
    this._home, {
    this.fetch = fetchPage,
    this.pause = Future<void>.delayed,
  });

  final BookHome _home;

  /// Gets a page.
  final Fetch fetch;

  /// Waits.
  final Future<void> Function(Duration time) pause;

  /// All that is known about [isbn]; null if no catalogue has it. Throws a
  /// [SourceUnavailable] if none answered at all.
  Future<BookInfo?> book(String isbn) async {
    final now = Moment.utc(_home.clock());
    final (usable, known) = _kept(isbn, now);
    if (usable) return known;
    BookInfo? found;
    var (asked, refused) = (0, 0);
    for (final source in BookSource.orderFor(isbn)) {
      if (_complete(found) && found!.author.isNotEmpty) break;
      asked++;
      try {
        final more = await _ask(source, isbn);
        if (more != null) found = _merged(found, more);
      } on SourceUnavailable catch (error) {
        _home.warn('ISBN $isbn: $error');
        refused++;
      }
    }
    if (refused == asked) {
      throw const SourceUnavailable('no book source answered');
    }
    if (_complete(found) || refused == 0) _keep(isbn, found, now);
    return found;
  }

  /// Keeps the name that the reader gave to a book that no catalogue has.
  void remember(String isbn, BookInfo info) =>
      _keep(isbn, info, Moment.utc(_home.clock()));

  (bool, BookInfo?) _kept(String isbn, Moment now) {
    final row = _load(_home.isbnCache)[isbn];
    if (row is! Map) return (false, null);
    final pages = row['pages'];
    final info = BookInfo(
      title: pythonStrOf(row['title'] ?? ''),
      author: pythonStrOf(row['author'] ?? ''),
      pages: pages is int ? pages : null,
      isbn: isbn,
    );
    if (_complete(info)) return (true, info);
    final checked = Moment.tryParse(pythonStrOf(row['checked_at'] ?? ''));
    if (checked == null || now - checked >= _askAgain) return (false, null);
    final empty = info.title.isEmpty && (info.pages ?? 0) == 0;
    return (true, empty ? null : info);
  }

  void _keep(String isbn, BookInfo? info, Moment now) {
    final all = _load(_home.isbnCache);
    all[isbn] = {
      'title': info?.title ?? '',
      'author': info?.author ?? '',
      'pages': info?.pages,
      'checked_at': '$now',
    };
    writeJson(_home.isbnCache, all, indent: 1);
  }

  double get _now => _home.clock().microsecondsSinceEpoch / 1000000;

  Future<BookInfo?> _ask(BookSource source, String isbn) async {
    final all = _load(_home.lookupSources);
    final mine = all[source.word];
    double of(String name) => switch (mine is Map ? mine[name] : null) {
      final num value => value.toDouble(),
      _ => 0,
    };
    final quiet = of('retry_after') - _now;
    if (quiet > 0) {
      throw SourceUnavailable(
        '${source.word} is backing off for another ${quiet.round()} s',
      );
    }
    final wait = _gap - (_now - of('last'));
    if (wait > 0) await pause(Duration(microseconds: (wait * 1e6).round()));
    void note({required double quiet}) {
      final now = _now;
      all[source.word] = {
        'last': now,
        'retry_after': quiet == 0 ? 0.0 : now + quiet,
        'backoff': quiet,
      };
      writeJson(_home.lookupSources, all, indent: 1);
    }

    final BookInfo? found;
    try {
      found = await source.ask(fetch, isbn, googleKey: _googleKey);
    } on Exception catch (error) {
      note(quiet: min(max(2 * of('backoff'), _firstBackoff), _longestBackoff));
      throw SourceUnavailable('${source.word}: $error');
    }
    note(quiet: 0);
    return found;
  }

  String get _googleKey => _home.googleKey.existsSync()
      ? pythonStrip(_home.googleKey.readAsStringSync())
      : '';

  Map<String, Object?> _load(File file) {
    if (!file.existsSync()) return {};
    try {
      final raw = pythonJsonDecodeBytes(file.readAsBytesSync());
      return raw is Map<String, Object?> ? {...raw} : {};
    } on Exception catch (error) {
      _home.warn('unreadable ${file.path} ($error); starting it again');
      return {};
    }
  }
}

bool _complete(BookInfo? info) =>
    info != null && info.title.isNotEmpty && (info.pages ?? 0) != 0;

BookInfo _merged(BookInfo? have, BookInfo more) => have == null
    ? more
    : BookInfo(
        title: have.title.isEmpty ? more.title : have.title,
        author: have.author.isEmpty ? more.author : have.author,
        pages: (have.pages ?? 0) == 0 ? more.pages : have.pages,
        isbn: have.isbn,
      );
