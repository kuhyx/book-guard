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
  const new({required this.span, this.verdict, this.by, this.error});

  /// The session's pages, `p. 40-52`.
  final String span;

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
  final sent = await api.gradingSince(session.id);
  if (sent == null || await api.flush() == 0) return;
  PhoneNote? note;
  try {
    note = await _ask(api, session, book, summary);
  } on PhoneClaudeException catch (failure) {
    // No Claude app (or not a phone): everything stays as it was.
    if (failure.code != PhoneClaudeException.notInstalled) {
      note = PhoneNote(span: session.span, error: failure.code);
    }
  } on Exception {
    note = PhoneNote(span: session.span, error: 'failed');
  }
  // Graded, cancelled or sent again meanwhile: a late answer is dropped.
  if (note == null || await api.gradingSince(session.id) != sent) return;
  await api.store.write(
    '$phoneNotePrefix${session.id}',
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'span': note.span,
          'verdict': ?note.verdict,
          'by': ?note.by?.name,
          'error': ?note.error,
        }),
      ),
    ),
  );
  phoneNotesChanged.value++;
}

Future<PhoneNote> _ask(
  GuardApi api,
  SessionInfo session,
  BookInfo? book,
  String summary,
) async {
  PhoneNote failed(String error) => PhoneNote(span: session.span, error: error);
  if (summary.trim().length < phoneMinChars) return failed('too_short');
  final pages = await phonePages(api, session);
  if (pages == null) return failed('no_pages');
  final author = book?.author ?? '';
  final title = book?.title ?? '';
  final stretch = PhoneStretch(
    label: title.isEmpty
        ? 'an unregistered book'
        : (author.isEmpty ? title : '$title -- $author'),
    isbn: book?.isbn ?? 'unknown',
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
  final answer = await PhoneClaude.instance.ask(
    PhoneAsk(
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
