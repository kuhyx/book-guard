import 'dart:async';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/phone_grade.dart';
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart';

const _verdicts = {
  'ok': 'It looks like the pages you read.',
  'other_text': 'It looks like another book, or another part of it.',
  'contradicts': 'Something in it seems to contradict the pages.',
};

// The small model knows less than Claude: its words claim no match.
const _smallVerdicts = {
  'ok': 'The small model saw nothing against it.',
  'other_text': 'The small model is not sure it is about these pages.',
  'contradicts': 'The small model thinks something may contradict the pages.',
};

const _nothingToDo = 'Nothing to do: the PC grades it when it is back.';

const _errors = {
  'too_short': 'It is very short: the PC fails that without reading it.',
  'no_pages': 'The phone has no copy of these pages, so it cannot check.',
  'not_set_up': 'Open the Claude app on this phone and finish its setup.',
  'not_logged_in': 'Open the Claude app on this phone and log in.',
  'limit': 'Claude is at its usage limit, and the small model could not help.',
  'offline': 'The phone is offline, and the small model could not help.',
  'no_local_model': 'The small model is not here yet: it downloads on Wi-Fi.',
  'no_vision': 'Only Claude can read the page photos, and it could not.',
  'timeout': 'The phone took too long.',
  'busy_update': 'The Claude app is updating.',
  'not_allowed': 'Update the Claude app on this phone.',
};

/// What the phone made of the summaries the PC has not graded yet. Never a
/// grade: no tick, and it says so.
class PhoneFeedback extends StatefulWidget {
  /// Creates the list.
  const new({required this.api, super.key});

  /// Where the notes are kept.
  final GuardApi api;

  @override
  State<PhoneFeedback> createState() => _PhoneFeedbackState();
}

class _PhoneFeedbackState extends State<PhoneFeedback> {
  List<PhoneNote> _notes = const [];

  @override
  void initState() {
    super.initState();
    phoneNotesChanged.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(PhoneFeedback old) {
    super.didUpdateWidget(old);
    _reload(); // the PC's verdict removes a note
  }

  @override
  void dispose() {
    phoneNotesChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    final notes = await phoneNotes(widget.api);
    if (mounted) setState(() => _notes = notes);
  }

  String _line(PhoneNote note) {
    if (note.asking) return 'Asking the phone…';
    final verdicts = note.by == AnsweredBy.phoneModel
        ? _smallVerdicts
        : _verdicts;
    return verdicts[note.verdict] ??
        _errors[note.error] ??
        'The phone could not check it.';
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final note in _notes)
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Provisional, from the phone: ${note.span}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(_line(note)),
              if (note.by case final by?) AnsweredByLabel(by),
              const SizedBox(height: AppSpacing.sm),
              Text(
                note.error == null
                    ? 'Not credited: only the PC grades it, when it is back.'
                    : 'Not credited. $_nothingToDo',
              ),
            ],
          ),
        ),
    ],
  );
}
