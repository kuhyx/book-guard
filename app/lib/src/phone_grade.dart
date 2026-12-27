/// Claude on the phone, then the small local model, while the PC cannot be
/// reached. **Feedback only**: the grade unlocks the desktop guard and only
/// the PC gives it. What the phone says stays in the app's own store under
/// [phoneNotePrefix] (never the outbox, the share, the error log or the
/// backup folder), and the queued summary request is left as it is.
library;

import 'dart:convert';

import 'package:book_guard_app/src/book_info.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/phone_pages.dart';
import 'package:book_guard_app/src/phone_prompt.dart';
import 'package:book_guard_app/src/phone_prompt_gen.dart';
import 'package:book_guard_app/src/session_info.dart';
import 'package:book_guard_app/src/summary_store.dart';
import 'package:flutter/foundation.dart';
import 'package:phone_claude/phone_claude.dart';

/// Bumped whenever a note is written, so an open screen reloads.
final phoneNotesChanged = ValueNotifier<int>(0);

/// What the phone said about one summary still waiting for the PC.
class PhoneNote {
  /// Creates the note.
  const new({
    required this.span,
    this.asking = false,
    this.verdict,
    this.by,
    this.error,
  });

  /// The session's pages, `p. 40-52`.
  final String span;

  /// The phone is still at it.
  final bool asking;

  /// One of [phoneVerdicts]; null when the phone could not check.
  final String? verdict;

  /// Which model on the phone answered.
  final AnsweredBy? by;

  /// Why it could not: a failure code, `no_pages` or `too_short`.
  final String? error;
}

/// The notes of the summaries the PC has not graded yet.
Future<List<PhoneNote>> phoneNotes(GuardApi api) async {
  final notes = <PhoneNote>[];
  for (final key in await api.store.list(phoneNotePrefix)) {
    final id = key.substring(phoneNotePrefix.length);
    final raw = await api.store.read(key);
    if (raw == null || await api.gradingSince(id) == null) continue;
    final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    notes.add(
      PhoneNote(
        span: '${json['span']}',
        asking: json['ask'] != null,
        verdict: json['verdict'] as String?,
        by: AnsweredBy.values.asNameMap()[json['by']],
        error: json['error'] as String?,
      ),
    );
  }
  return notes;
}

/// Sends the outbox; when the summary of [session] is still on the phone
/// after that, asks the phone what it makes of it.
Future<void> askPhoneIfUnsent(
  GuardApi api,
  SessionInfo session,
  BookInfo? book,
  String summary,
) async {
  await api.flush();
  // The phone is looked for only when the summary could not go. With no
  // Claude app (or not a phone) everything stays as it was.
  if (await _unsent(api, session.id) == null || !await _installed()) return;
  await _run(api, {
    'ask': phoneUlid(),
    'span': session.span,
    'session': {
      'id': session.id,
      'start_page': session.startPage,
      'end_page': session.endPage,
      'pages': session.pages,
      'estimated': session.estimated,
      'retry': {'missing': session.retry?.missing ?? const <String>[]},
    },
    if (book != null)
      'book': {'isbn': book.isbn, 'title': book.title, 'author': book.author},
    'summary': summary,
  });
}

/// Asks again, under the same id, what an earlier run of the app left
/// unanswered: that joins a question the phone still runs (one it had
/// finished runs once more).
Future<void> resumePhoneAsks(GuardApi api) async {
  for (final key in await api.store.list(phoneNotePrefix)) {
    final note = await _note(api, key.substring(phoneNotePrefix.length));
    if (note case {'ask': final String id} when !api.phoneAsking.contains(id)) {
      await _run(api, note);
    }
  }
}

/// Forgets the note of [sessionId], withdrawing a question still open.
Future<void> dropPhoneNote(GuardApi api, String sessionId) async {
  if (await _note(api, sessionId) case {'ask': final String id}) {
    api.phoneAsking.remove(id);
    await PhoneClaude.instance.cancel(id);
  }
  await api.store.delete('$phoneNotePrefix$sessionId');
  phoneNotesChanged.value++;
}

/// Run before [path] goes to the PC: a question the phone may still have
/// open on it is withdrawn first. False holds the request back.
Future<bool> withdrawPhoneAsk(GuardApi api, String path) async {
  for (final key in await api.store.list(phoneNotePrefix)) {
    final sessionId = key.substring(phoneNotePrefix.length);
    final note = await _note(api, sessionId);
    if (note case {'ask': final String id, 'request': final String request}
        when request == path) {
      // A PC that is off throws here, and the phone goes on with it.
      await api.dav.getText('Reading/state.json');
      api.phoneAsking.remove(id);
      if (!await PhoneClaude.instance.cancel(id)) return false;
      await api.store.delete(key);
      phoneNotesChanged.value++;
    }
  }
  return true;
}

Future<bool> _installed() async {
  try {
    await PhoneClaude.instance.status();
  } on PhoneClaudeException catch (failure) {
    return failure.code != PhoneClaudeException.notInstalled;
  }
  return true;
}

Future<Map<String, dynamic>?> _note(GuardApi api, String sessionId) async {
  final raw = await api.store.read('$phoneNotePrefix$sessionId');
  return raw == null
      ? null
      : jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
}

Future<void> _write(
  GuardApi api,
  String sessionId,
  Map<String, Object?> note,
) => api.store.write(
  '$phoneNotePrefix$sessionId',
  Uint8List.fromList(utf8.encode(jsonEncode(note))),
);

/// Where the summary of [sessionId] waits in the outbox, if it still does.
Future<String?> _unsent(GuardApi api, String sessionId) =>
    api.outbox.waitingPath((path, body) {
      if (!path.startsWith('requests/')) return false;
      final request = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      return request['type'] == 'summary' && request['session_id'] == sessionId;
    });

/// Puts [question] on disk, asks it, and keeps what came back.
Future<void> _run(GuardApi api, Map<String, dynamic> question) async {
  final id = question['ask'] as String;
  final session = SessionInfo.fromJson(
    question['session'] as Map<String, dynamic>,
  );
  final sent = await api.gradingSince(session.id);
  final request = await _unsent(api, session.id);
  if (sent == null || request == null) {
    await dropPhoneNote(api, session.id);
    return;
  }
  api.phoneAsking.add(id);
  await _write(api, session.id, {...question, 'request': request});
  // Sends it if the PC is there, which withdraws the question again.
  await api.flush();
  if (await _unsent(api, session.id) == null) {
    await dropPhoneNote(api, session.id);
    return;
  }
  PhoneNote note;
  try {
    note = await _ask(api, session, question, () {
      // Withdrawn while the pages were read: it must not start now.
      if (!api.phoneAsking.contains(id)) {
        throw const PhoneClaudeException(PhoneClaudeException.cancelled);
      }
      phoneNotesChanged.value++;
    });
  } on PhoneClaudeException catch (failure) {
    if (failure.code == PhoneClaudeException.cancelled) return;
    note = PhoneNote(span: session.span, error: failure.code);
  } on Exception {
    note = PhoneNote(span: session.span, error: 'failed');
  }
  // Graded, cancelled or sent again meanwhile: a late answer is dropped.
  if ((await _note(api, session.id))?['ask'] != id ||
      await api.gradingSince(session.id) != sent) {
    return;
  }
  await _write(api, session.id, {
    'span': note.span,
    'verdict': ?note.verdict,
    'by': ?note.by?.name,
    'error': ?note.error,
  });
  phoneNotesChanged.value++;
}

Future<PhoneNote> _ask(
  GuardApi api,
  SessionInfo session,
  Map<String, dynamic> question,
  void Function() beforeAsk,
) async {
  final summary = question['summary'] as String;
  final book = question['book'] as Map<String, dynamic>?;
  PhoneNote failed(String error) => PhoneNote(span: session.span, error: error);
  if (summary.trim().length < phoneMinChars) return failed('too_short');
  final pages = await phonePages(api, session);
  if (pages == null) return failed('no_pages');
  final author = '${book?['author'] ?? ''}';
  final title = '${book?['title'] ?? ''}';
  final stretch = PhoneStretch(
    label: title.isEmpty
        ? 'an unregistered book'
        : (author.isEmpty ? title : '$title -- $author'),
    isbn: '${book?['isbn'] ?? 'unknown'}',
    pages: session.pages > 0
        ? session.pages
        : session.endPage - session.startPage + 1,
    start: pages.start,
    check: pages.check,
    end: pages.end,
    ebook: session.estimated,
    span: pages.span,
    checklist: session.retry?.missing ?? const [],
    summary: summary,
  );
  // Photos the phone has no text of: only Claude can read them.
  final local = pages.files.isEmpty ? stretch.localPrompt : '';
  beforeAsk();
  final answer = await PhoneClaude.instance.ask(
    PhoneAsk(
      id: question['ask'] as String,
      system: phoneSystem,
      prompt: stretch.prompt,
      schema: phoneSchema,
      files: pages.files,
      tools: pages.files.isEmpty ? const [] : const ['Read'],
      local: local.isEmpty
          ? null
          : PhoneLocal(prompt: local, system: phoneSystem),
    ),
  );
  final verdict = switch (answer.data) {
    {'verdict': final String given} => given,
    _ => null,
  };
  if (verdict == null || !phoneVerdicts.contains(verdict)) {
    return failed('model_error');
  }
  // Only the verdict is kept: the model's words could hold the answers.
  return PhoneNote(span: session.span, verdict: verdict, by: answer.by);
}
