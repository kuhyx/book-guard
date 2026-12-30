import 'dart:async';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/phone_grade.dart';
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart';

/// An icon and the one word beside it.
typedef _Line = (IconData, String);

const Map<String, _Line> _verdicts = {
  'ok': (Icons.menu_book, 'Matching'),
  'other_text': (Icons.swap_horiz, 'Mismatch'),
  'contradicts': (Icons.report_problem, 'Contradiction'),
};

// The small model knows less than Claude: its words claim no match.
const Map<String, _Line> _smallVerdicts = {
  'ok': (Icons.thumbs_up_down, 'Plausible'),
  'other_text': (Icons.swap_horiz, 'Unsure'),
  'contradicts': (Icons.report_problem, 'Doubtful'),
};

const Map<String, _Line> _errors = {
  'too_short': (Icons.short_text, 'Short'),
  'no_pages': (Icons.hide_image, 'Pageless'),
  'not_set_up': (Icons.settings, 'Setup'),
  'not_logged_in': (Icons.login, 'Login'),
  'limit': (Icons.hourglass_disabled, 'Limit'),
  'offline': (Icons.wifi_off, 'Offline'),
  'no_local_model': (Icons.wifi, 'Downloading'),
  'no_vision': (Icons.image_not_supported, 'Unreadable'),
  'timeout': (Icons.timer_off, 'Timeout'),
  'busy_update': (Icons.system_update, 'Updating'),
  'not_allowed': (Icons.system_update_alt, 'Outdated'),
};

/// The errors only the Claude app can mend: their tooltip names it.
const _inClaude = {'not_set_up', 'not_logged_in', 'not_allowed'};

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

  _Line _line(PhoneNote note) {
    if (note.asking) return (Icons.phone_android, 'Asking…');
    final verdicts = note.by == AnsweredBy.phoneModel
        ? _smallVerdicts
        : _verdicts;
    return verdicts[note.verdict] ??
        _errors[note.error] ??
        (Icons.help_outline, 'Unchecked');
  }

  Widget _row(IconData icon, String word) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: AppSpacing.sm),
      Flexible(child: Text(word)),
    ],
  );

  Widget _answer(PhoneNote note) {
    final (icon, word) = _line(note);
    final row = _row(icon, word);
    if (!_inClaude.contains(note.error)) return row;
    return AppTip(word: 'Claude', demo: AppDemo.open, child: row);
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
                'Provisional ${note.span}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              _answer(note),
              if (note.by case final by?) AnsweredByLabel(by),
              const SizedBox(height: AppSpacing.sm),
              // Only the PC grades it, once it is back.
              _row(Icons.computer, 'Uncredited'),
            ],
          ),
        ),
    ],
  );
}
