/// What the public catalogues know about a book.
///
/// Biblioteka Narodowa is the Polish national bibliography: complete for Polish
/// books, with the printed number of pages. e-ISBN holds what the Polish
/// publishers registered. Google Books refuses often without a key of its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';

/// A catalogue did not answer. That is not "no such book", which is an answer.
class SourceUnavailable implements IOException {
  /// Creates it.
  const new(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// One edition.
class BookInfo {
  /// Creates it.
  const new({
    required this.title,
    required this.isbn,
    this.author = '',
    this.pages,
  });

  /// Its title; can be empty.
  final String title;

  /// Who wrote it; can be empty.
  final String author;

  /// The printed number of pages, if known.
  final int? pages;

  /// Its number, if known.
  final String? isbn;
}

/// The body of the page at an address; null if there is no such page. Throws a
/// [SourceUnavailable].
typedef Fetch = Future<List<int>?> Function(Uri url);

const _patience = Duration(seconds: 15);

/// The real one.
Future<List<int>?> fetchPage(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = _patience
    ..userAgent = 'book-guard/1.0 (github.com/kuhyx/book-guard)';
  try {
    return await _get(client, url).timeout(_patience);
  } on TimeoutException {
    throw SourceUnavailable('${url.host} unreachable (timed out)');
  } on IOException catch (error) {
    if (error is SourceUnavailable) rethrow;
    throw SourceUnavailable('${url.host} unreachable ($error)');
  } finally {
    client.close(force: true);
  }
}

Future<List<int>?> _get(HttpClient client, Uri url) async {
  final response = await (await client.getUrl(url)).close();
  final body = [for (final part in await response.toList()) ...part];
  return switch (response.statusCode) {
    HttpStatus.ok => body,
    HttpStatus.notFound => null,
    final code => throw SourceUnavailable('${url.host} answered $code'),
  };
}

/// Where a book can be looked up.
enum BookSource {
  /// The Polish national bibliography.
  bibliotekaNarodowa('biblioteka-narodowa'),

  /// Open Library.
  openLibrary('openlibrary'),

  /// The Polish publishers.
  eIsbn('e-isbn'),

  /// Google Books.
  googleBooks('google-books');

  new(this.word);

  /// Its name in `lookup_sources.json`.
  final String word;

  /// Which to ask for [isbn], best first: a Polish number is best known in
  /// Poland.
  static List<BookSource> orderFor(String isbn) {
    final polish =
        isbn.startsWith('97883') ||
        (isbn.length == 10 && isbn.startsWith('83'));
    return [
      if (polish) bibliotekaNarodowa,
      openLibrary,
      if (!polish) bibliotekaNarodowa,
      eIsbn,
      googleBooks,
    ];
  }

  /// What it knows about [isbn]; null if it has no such book. [googleKey] can
  /// be empty. Throws a [SourceUnavailable], or a [FormatException] for an
  /// answer that is no JSON.
  Future<BookInfo?> ask(Fetch fetch, String isbn, {String googleKey = ''}) =>
      switch (this) {
        bibliotekaNarodowa => _askBiblioteka(fetch, isbn),
        openLibrary => _askOpenLibrary(fetch, isbn),
        eIsbn => _askEIsbn(fetch, isbn),
        googleBooks => _askGoogle(fetch, isbn, googleKey),
      };
}

/// The books whose title is like [title], best match first.
Future<List<BookInfo>> searchTitle(Fetch fetch, String title) async {
  final doc = await _json(
    fetch,
    Uri.https('openlibrary.org', '/search.json', {
      'title': title,
      'fields': 'title,author_name,number_of_pages_median,isbn',
      'limit': '8',
    }),
  );
  return [
    if (doc case {'docs': final List<Object?> rows})
      for (final row in rows)
        if (row is Map)
          BookInfo(
            title: pythonStrOf(row['title'] ?? ''),
            author: switch (row['author_name']) {
              [final first, ...] => pythonStrOf(first),
              _ => '',
            },
            pages: _count(row['number_of_pages_median']),
            isbn: _bestIsbn(row['isbn']),
          ),
  ];
}

// The one with 13 digits, or any.
String? _bestIsbn(Object? values) {
  if (values is! List) return null;
  final all = [for (final value in values) pythonStrOf(value)];
  return all.where((isbn) => isbn.length == 13).firstOrNull ?? all.firstOrNull;
}

Future<Object?> _json(Fetch fetch, Uri url) async {
  final body = await fetch(url);
  return body == null || body.isEmpty ? null : jsonDecode(utf8.decode(body));
}

int? _count(Object? pages) => pages is int && pages > 0 ? pages : null;

String _whole(String title, String subtitle) =>
    subtitle.isEmpty ? title : '$title: $subtitle';

Future<BookInfo?> _askOpenLibrary(Fetch fetch, String isbn) async {
  final doc = await _json(
    fetch,
    Uri.https('openlibrary.org', '/isbn/$isbn.json'),
  );
  if (doc is! Map) return null;
  return BookInfo(
    title: pythonStrOf(doc['title'] ?? ''),
    author: await _authorOf(fetch, doc),
    pages: _count(doc['number_of_pages']),
    isbn: isbn,
  );
}

// An edition names only the page of its author.
Future<String> _authorOf(Fetch fetch, Map<Object?, Object?> edition) async {
  if (edition case {'authors': [{'key': final String key}, ...]}) {
    try {
      final author = await _json(
        fetch,
        Uri.https('openlibrary.org', '$key.json'),
      );
      if (author is Map) return pythonStrOf(author['name'] ?? '');
    } on SourceUnavailable {
      return '';
    } on FormatException {
      return '';
    }
  }
  return '';
}

Future<BookInfo?> _askBiblioteka(Fetch fetch, String isbn) async {
  for (final form in [isbn, ?isbn10Of(isbn)]) {
    final doc = await _json(
      fetch,
      Uri.https('data.bn.org.pl', '/api/institutions/bibs.json', {
        'isbnIssn': form,
        'limit': '5',
      }),
    );
    if (doc case {'bibs': final List<Object?> records}) {
      for (final record in records) {
        if (record is! Map<String, Object?>) continue;
        final numbers = pythonStrOf(record['isbnIssn'] ?? '');
        if (!numbers.split(_space).contains(form)) continue;
        String part(String tag, String code) => _marc(record, tag)[code] ?? '';
        return BookInfo(
          title: _whole(_bare(part('245', 'a')), _bare(part('245', 'b'))),
          author: _firstLast(part('100', 'a')),
          pages: pagesOfExtent(part('300', 'a')),
          isbn: isbn,
        );
      }
    }
  }
  return null;
}

// The parts of the first field [tag] of a MARC record; the first of each code.
Map<String, String> _marc(Map<String, Object?> record, String tag) {
  if (record case {'marc': {'fields': final List<Object?> fields}}) {
    for (final field in fields) {
      if (field is! Map || field[tag] is! Map) continue;
      final parts = <String, String>{};
      if (field[tag] case {'subfields': final List<Object?> rows}) {
        for (final row in rows) {
          if (row is! Map<String, Object?>) continue;
          for (final MapEntry(key: code, value: text) in row.entries) {
            parts.putIfAbsent(code, () => pythonStrOf(text));
          }
        }
      }
      return parts;
    }
  }
  return const {};
}

Future<BookInfo?> _askEIsbn(Fetch fetch, String isbn) async {
  final body = await fetch(
    Uri.https('e-isbn.pl', '/IsbnWeb/api.xml', {'isbn': isbn}),
  );
  final xml = utf8.decode(body ?? const []);
  if (!xml.contains('<Product')) return null;
  String field(String tag) =>
      pythonStrip(RegExp('<$tag>([^<]*)</$tag>').firstMatch(xml)?[1] ?? '');
  final inverted = _firstLast(field('PersonNameInverted'));
  // 03 is the unit "pages".
  final pages = field('ExtentUnit') == '03' ? field('ExtentValue') : '';
  return BookInfo(
    title: _whole(field('TitleText'), field('Subtitle')),
    author: inverted.isEmpty ? field('PersonName') : inverted,
    pages: _digits.hasMatch(pages) ? _count(int.parse(pages)) : null,
    isbn: isbn,
  );
}

Future<BookInfo?> _askGoogle(Fetch fetch, String isbn, String key) async {
  final doc = await _json(
    fetch,
    Uri.https('www.googleapis.com', '/books/v1/volumes', {
      'q': 'isbn:$isbn',
      if (key.isNotEmpty) 'key': key,
    }),
  );
  if (doc case {'items': [final Map<String, Object?> first, ...]}) {
    final volume = first['volumeInfo'];
    final facts = volume is Map<String, Object?>
        ? volume
        : const <String, Object?>{};
    return BookInfo(
      title: _whole(
        pythonStrOf(facts['title'] ?? ''),
        pythonStrOf(facts['subtitle'] ?? ''),
      ),
      author: switch (facts['authors']) {
        [final one, ...] => pythonStrOf(one),
        _ => '',
      },
      pages: _count(facts['pageCount']),
      isbn: isbn,
    );
  }
  return null;
}

final _digits = RegExp(r'^[0-9]+$');
final _space = RegExp(r'\s+');
final _brackets = RegExp(r'\[[^\]]*\]');
final _pageCount = RegExp(
  r'(\d+)\s*,?\s*(?:s\.|s(?![\p{L}\p{N}_])|str|stron|p\.|pages)',
  unicode: true,
);

/// The old form of a 978 number, which is all that older records have.
String? isbn10Of(String isbn) {
  if (isbn.length != 13 || !isbn.startsWith('978')) return null;
  final core = isbn.substring(3, 12);
  if (!_digits.hasMatch(core)) return null;
  var sum = 0;
  for (var at = 0; at < core.length; at++) {
    sum += (10 - at) * int.parse(core[at]);
  }
  final check = (11 - sum % 11) % 11;
  return '$core${check == 10 ? 'X' : check}';
}

/// The number of pages in words like `406, [2] strony`. Pages in brackets have
/// no number, so no photo can show one.
int? pagesOfExtent(String extent) {
  final found = _pageCount.firstMatch(extent.replaceAll(_brackets, ''))?[1];
  return found == null ? null : int.parse(found);
}

final _tail = RegExp(r'[ :/;,.]+$');

String _bare(String text) =>
    pythonStrip(pythonStrip(text).replaceFirst(_tail, ''));

// "Sheridan, Michael" as "Michael Sheridan".
String _firstLast(String name) {
  final text = _bare(name);
  final at = text.indexOf(', ');
  if (at < 0) return text;
  final (last, first) = (text.substring(0, at), text.substring(at + 2));
  return first.isEmpty ? last : '$first $last';
}
