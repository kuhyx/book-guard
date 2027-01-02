/// The reader's notes by book, written in the app.
///
/// They live outside the signed ledger, as a note has no value. The app names
/// each note, so a note that is sent twice or changed is the same one; the
/// newer time wins. Nothing is ever deleted: a change keeps the old text under
/// `previous`, and an empty text is refused.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/json_file.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/response.dart';
import 'package:book_guard_pc/src/stable_sort.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

final _noteId = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
final _digits = RegExp(r'^[0-9]+$');

const _longest = 20000;
const _longestChapter = 300;

/// A note, as the file and the app have it.
extension type const Note(Map<String, Object?> row)
    implements Map<String, Object?> {
  /// The book.
  String get isbn => _text('isbn');

  /// What was written.
  String get text => _text('text');

  /// Where; empty if the app did not know.
  String get chapter => _text('chapter');

  /// The page, if the reader gave one.
  int? get page => row['page'] as int?;

  /// When it was written first.
  String get createdAt => _text('created_at');

  /// When it was last changed.
  String get updatedAt => _text('updated_at');

  String _text(String name) => row[name] as String? ?? '';
}

/// The notes on [isbn], by page; those with no page are last.
List<Note> notesOf(Map<String, Note> notes, String isbn) =>
    stableSorted(notes.values.where((note) => note.isbn == isbn), (one, other) {
      final (here, there) = (one.page, other.page);
      if ((here == null) != (there == null)) return here == null ? 1 : -1;
      final byPage = (here ?? 0).compareTo(there ?? 0);
      return byPage != 0 ? byPage : one.createdAt.compareTo(other.createdAt);
    });

/// The notes on disk.
extension NotesFile on BookHome {
  /// Every note by its name; a file that holds none throws, so that it is
  /// never written over.
  Map<String, Note> loadNotes() {
    if (!notes.existsSync()) return {};
    final raw = pythonJsonDecodeBytes(notes.readAsBytesSync());
    if (raw is! Map<String, Object?>) {
      throw CorruptFileError('${notes.path} is not a notes file');
    }
    return {
      for (final MapEntry(:key, :value) in raw.entries)
        if (value is Map<String, Object?>) key: Note(value),
    };
  }

  /// Keeps one note, or its change.
  Future<Response> saveNote(Map<String, Object?> request) async {
    if (_wrongWith(request) case final problem?) {
      warn('note refused: $problem');
      return Response.no('bad_note');
    }
    final id = pythonStrOf(request['note_id']);
    final text = pythonStrip(request['text']! as String);
    final updated = _when(request['updated_at']);
    return await exclusive(dataFolder, () async {
      final all = loadNotes();
      final old = all[id];
      if (old != null && old.updatedAt.compareTo(updated) > 0) {
        return Response.ok('note_kept');
      }
      all[id] = Note({
        'id': id,
        'isbn': pythonStrOf(request['isbn']),
        'text': text,
        'page': _page(request['page']),
        'chapter': _chapter(request['chapter']),
        'created_at': old == null
            ? _when(request['created_at'])
            : old['created_at'] ?? updated,
        'updated_at': updated,
        'previous': [
          ...?(old?['previous'] as List<Object?>?),
          if (old != null && old['text'] != text)
            {'text': old.text, 'updated_at': old.updatedAt},
        ],
      });
      writeJson(notes, all, indent: 1);
      return Response.ok(old == null ? 'note_saved' : 'note_updated');
    });
  }

  String? _wrongWith(Map<String, Object?> request) {
    if (!_noteId.hasMatch(pythonStrOf(request['note_id'] ?? ''))) {
      return 'it needs an id of 8-64 letters, digits, - or _';
    }
    final text = request['text'];
    if (text is! String || pythonStrip(text).isEmpty) return 'it is empty';
    if (text.runes.length > _longest) return 'it is over $_longest signs';
    final isbn = pythonStrOf(request['isbn'] ?? '');
    return ledger.load().books.any((book) => book.isbn == isbn)
        ? null
        : 'no registered book has ISBN $isbn';
  }

  // A time of the app in UTC; with no zone it is UTC already.
  String _when(Object? raw) {
    final text = raw is String ? raw : '';
    final at =
        Moment.tryParseZoned(text) ??
        Moment.tryParse('$text+00:00') ??
        Moment.tryParse('${text}T00:00+00:00');
    if (at == null) warn('note time $raw is not ISO; using now');
    return isoUtc(at?.at ?? clock());
  }
}

String _chapter(Object? raw) => cut(
  pythonTruthOf(raw) ? pythonStrip(pythonStrOf(raw)) : '',
  _longestChapter,
);

int? _page(Object? raw) {
  if (raw is! int && raw is! String) return null;
  final text = pythonStrip('$raw');
  final page = _digits.hasMatch(text) ? int.tryParse(text) : null;
  return page == null || page <= 0 ? null : page;
}
