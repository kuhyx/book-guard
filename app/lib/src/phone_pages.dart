import 'dart:convert';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/phone_prompt.dart';
import 'package:book_guard_app/src/session_info.dart';
import 'package:phone_claude/phone_claude.dart';

/// Store prefix of what the phone said about a summary.
const phoneNotePrefix = 'phone_grade/';

/// Store prefix of the text read in the app. Not written any more (in-app
/// reading asks for no summary); read for a summary queued before that.
const phoneTextPrefix = 'phone_text/';

/// Store prefix of the PC's session detail (the photos' text).
const phoneDetailPrefix = 'phone_detail/';

/// What the phone can show a model of a stretch.
typedef PhonePages = ({
  PhonePage start,
  PhonePage end,
  PhonePage? check,
  String span,
  List<PhoneFile> files,
});

/// Keeps the PC's copy of [session]'s page text while it can be reached.
Future<void> keepSessionDetail(GuardApi api, SessionInfo session) async {
  if (session.detail.isEmpty) return;
  try {
    final bytes = await api.fetchBytes(session.detail);
    if (bytes != null) {
      await api.store.write('$phoneDetailPrefix${session.id}', bytes);
    }
  } on Exception {
    // The PC is away: what was kept before stays.
  }
}

/// The pages of [session] as the phone has them: the text read in the app,
/// else the PC's transcripts, else the two photos; null when it has none.
Future<PhonePages?> phonePages(GuardApi api, SessionInfo session) async {
  final first = (page: session.startPage, text: '');
  final last = (page: session.endPage, text: '');
  if (session.estimated) {
    final raw = await api.store.read('$phoneTextPrefix${session.id}');
    final text = raw == null ? '' : utf8.decode(raw).trim();
    if (text.isEmpty) return null;
    return (
      start: first,
      end: last,
      check: null,
      span: text,
      files: const <PhoneFile>[],
    );
  }
  final byRole = await _transcripts(api, session.id);
  final start = byRole['start'];
  final end = byRole['end'];
  if (start != null && end != null) {
    return (
      start: start,
      end: end,
      check: byRole['check'],
      span: '',
      files: const <PhoneFile>[],
    );
  }
  final shas = session.id.replaceFirst('session:', '').split('-');
  if (shas.length != 2) return null;
  final entries = await api.journal.load();
  final files = <PhoneFile>[];
  for (final (sha, name) in [(shas[0], 'start.jpg'), (shas[1], 'stop.jpg')]) {
    final entry = entries.where((e) => e.sha.startsWith(sha)).firstOrNull;
    final bytes = entry == null || sha.isEmpty
        ? null
        : await api.store.read('photos/${entry.name}');
    if (bytes == null) return null;
    files.add(PhoneFile.bytes(name, bytes));
  }
  return (
    start: (page: session.startPage, text: '(see the photo start.jpg)'),
    end: (page: session.endPage, text: '(see the photo stop.jpg)'),
    check: null,
    span: '',
    files: files,
  );
}

Future<Map<String, PhonePage>> _transcripts(GuardApi api, String id) async {
  final raw = await api.store.read('$phoneDetailPrefix$id');
  if (raw == null) return const {};
  final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
  final photos = json['photos'] as List<Object?>? ?? const [];
  return {
    for (final photo in photos.whereType<Map<String, dynamic>>())
      if (photo case {'role': final String role, 'text': final String text}
          when text.trim().isNotEmpty)
        role: (page: int.tryParse('${photo['page']}') ?? 0, text: text),
  };
}
