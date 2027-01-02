/// The commands about books: find, register, switch, attach, list.
library;

import 'dart:io';

import 'package:book_guard_pc/src/book_files.dart';
import 'package:book_guard_pc/src/book_sources.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/embedder.dart';
import 'package:book_guard_pc/src/index_job.dart';
import 'package:book_guard_pc/src/library.dart';
import 'package:book_guard_pc/src/library_text.dart';
import 'package:book_guard_pc/src/ocr.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/arguments.dart';
import 'package:python_compat/python_compat.dart';

/// Them.
extension BookVerbs on Program {
  /// By name.
  Map<String, Verb> get bookVerbs => {
    'search': (
      use: "find a book's ISBN by title",
      takes: const Arguments(
        places: [(name: 'title', kind: Kind.text, optional: false)],
      ),
      run: _search,
    ),
    'add': (
      use: 'register the book you are reading',
      takes: const Arguments(
        options: {
          '--pages': Option(kind: Kind.integer),
          '--file': Option(),
        },
        places: [(name: 'isbn', kind: Kind.text, optional: false)],
      ),
      run: _add,
    ),
    'switch': (
      use: 'read a registered book again',
      takes: const Arguments(
        places: [(name: 'isbn', kind: Kind.text, optional: false)],
      ),
      run: _switch,
    ),
    'pages': (
      use: "set the current book's last page",
      takes: const Arguments(
        places: [(name: 'pages', kind: Kind.integer, optional: false)],
      ),
      run: _pages,
    ),
    'attach': (
      use: "attach the current book's ebook file (any format)",
      takes: const Arguments(
        places: [(name: 'file', kind: Kind.text, optional: false)],
      ),
      run: (values) => _attach('${values['file']}'),
    ),
    'library': (
      use: 'every book, its sessions and notes',
      takes: const Arguments(
        options: {'--isbn': Option(), '--export': Option()},
      ),
      run: _library,
    ),
  };

  Future<int> _search(Map<String, Object> values) async {
    final List<BookInfo> hits;
    try {
      hits = await searchTitle(fetch, '${values['title']}');
    } on SourceUnavailable catch (error) {
      home.warn('title search failed: $error');
      complain('Open Library unreachable: $error');
      return 1;
    }
    if (hits.isEmpty) {
      emit('No matches.');
      return 1;
    }
    String or(String? text, String other) =>
        text == null || text.isEmpty ? other : text;
    for (final (at, hit) in hits.indexed) {
      final pages = switch (hit.pages) {
        null || 0 => '?',
        final count => '$count',
      };
      emit(
        '${at + 1}. ${hit.title} -- ${or(hit.author, '?')} ($pages p) '
        'ISBN ${or(hit.isbn, '-')}',
      );
    }
    emit('\nRegister one with: book-guard add <ISBN>');
    return 0;
  }

  Future<int> _add(Map<String, Object> values) async {
    final said = await app.register(
      '${values['isbn']}',
      pages: values['--pages'] as int?,
    );
    emit(said.line);
    if (!said.ok) return 1;
    final file = '${values['--file'] ?? ''}';
    return file.isEmpty ? 0 : await _attach(file);
  }

  Future<int> _switch(Map<String, Object> values) async {
    final isbn = '${values['isbn']}';
    final book = await app.switchTo(isbn);
    if (book == null) {
      complain('ISBN $isbn is not registered; add it first');
      return 1;
    }
    final last = book.pages == null ? '' : ', last page ${book.pages}';
    emit('Now reading: ${book.label}$last');
    return 0;
  }

  Future<int> _pages(Map<String, Object> values) async {
    final pages = values['pages']! as int;
    final book = await exclusive(home.dataFolder, () async {
      final book = home.ledger.load().books.lastOrNull;
      if (book == null) return null;
      return home.register(
        isbn: book.isbn,
        title: book.title,
        author: book.author,
        pages: pages,
      );
    });
    if (book == null) {
      complain('No book registered yet.');
      return 1;
    }
    emit('${book.label}: last page $pages');
    return 0;
  }

  Future<int> _attach(String typed) async {
    final user = Platform.environment['HOME'] ?? '';
    final path = typed.startsWith('~/') ? '$user${typed.substring(1)}' : typed;
    try {
      var said = '';
      final mine = await tryExclusive(home.dataFolder, indexLock, () async {
        said = await home.attach(File(path), embed: embed);
      }, warn: home.warn);
      emit(mine ? said : 'an index run is going; attach again when it ends');
      return mine ? 0 : 1;
    } on BookFileError catch (error) {
      return _notAttached(error);
    } on EmbedderError catch (error) {
      return _notAttached(error);
    }
  }

  int _notAttached(Exception error) {
    home.warn('attach failed: $error');
    complain('Not attached: $error');
    return 1;
  }

  Future<int> _library(Map<String, Object> values) async {
    final export = values['--export'];
    if (export != null && export != 'md') {
      throw UsageError(
        'argument --export: invalid choice: ${pythonReprOf('$export')} '
        '(choose from md)',
      );
    }
    var books = home.libraryBooks(await home.snapshot(pools));
    final typed = '${values['--isbn'] ?? ''}';
    if (typed.isNotEmpty) {
      final isbn = normaliseIsbn(typed) ?? typed;
      books = [
        for (final one in books)
          if (one.book.isbn == isbn) one,
      ];
      if (books.isEmpty) {
        complain('No registered book has ISBN $typed.');
        return 1;
      }
    }
    final text = export == 'md'
        ? libraryMarkdown(books).trimRight()
        : (typed.isEmpty ? libraryLines(books) : bookDetail(books.first)).join(
            '\n',
          );
    emit(text);
    return 0;
  }
}
