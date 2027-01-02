/// The state as plain text: for the command line, `NEXT.txt` and the app.
library;

import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/photo_record.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';

/// The days as Python's `%a` names them, Monday first.
const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The months as Python's `%B` names them.
const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

const Map<String, String> _statusText = {
  SessionState.needsQuiz: 'write the summary at the PC (book-guard quiz)',
  SessionState.tooFast: 'not counted: under 35 s per page',
  ViewStatus.credited: 'credited',
  ViewStatus.overlap: 'not counted: read in the app at the same time',
};

String _two(int value) => '$value'.padLeft(2, '0');

String _time(DateTime here) => '${_two(here.hour)}:${_two(here.minute)}';

String _pages(Session session) =>
    '${session.estimated ? '≈ ' : ''}p. ${session.start.page}-'
    '${session.shownEnd}';

/// One session: its pages, its time, and what it still needs.
String sessionLine(SessionView view) {
  final session = view.session;
  final here = session.startedAt.at.toLocal();
  final needs =
      view.status == SessionState.needsQuiz && view.verdicts.isNotEmpty
      ? 'summary failed: rewrite it (book-guard quiz)'
      : _statusText[view.status]!;
  return '${_pages(session)} (${session.pages} p, ${session.minutes} min) '
      '${weekdayNames[here.weekday - 1]} ${_two(here.day)}.${_two(here.month)} '
      '${_time(here)} -- $needs';
}

const _noBook =
    "No book registered: search it in the app's Book tab, or photograph "
    'the barcode';

String _quizLine(SessionView view) =>
    '${view.verdicts.isEmpty ? 'WRITE A' : 'REWRITE THE'} SUMMARY at the PC '
    'for ${_pages(view.session)}';

String _startLine(PhotoRecord start) =>
    'Reading since p. ${start.page} (${_dayAndTime(start.taken)}) -- '
    'photograph the page where you stop';

/// The text of a snapshot.
extension Render on Snapshot {
  /// What to do next, the most urgent first; empty if nothing waits.
  List<String> get todoLines => [
    for (final view in awaitingQuiz) _quizLine(view),
    if (openStart case final start?) _startLine(start),
    if (book == null) _noBook,
  ];

  /// The whole state for a person, with the last [recent] sessions.
  List<String> statusLines({int recent = 6}) {
    final last = book?.pages ?? 0;
    final pages = last == 0 ? '' : ', last page $last';
    final todo = todoLines;
    final old = sessions.length - recent;
    return [
      '${verdict.locked ? 'LOCKED' : 'unlocked'}: ${verdict.reason}',
      'Book: ${book?.label ?? '(none)'}$pages',
      _monthLine,
      _todayLine,
      if (pace.unplaced != 0) _debtLine,
      'Escapes left this month: $escapesLeft',
      if (todo.isNotEmpty) ...[
        '',
        'Next:',
        for (final line in todo) '  * $line',
      ],
      if (sessions.isNotEmpty) ...[
        '',
        'Recent sessions:',
        for (final view in sessions.skip(old < 0 ? 0 : old))
          '  ${sessionLine(view)}',
      ],
    ];
  }

  String get _monthLine {
    final plan = pace.plan;
    final credit = plan.carriedCredit;
    return '${monthNames[today.month - 1]} ${today.year}: '
        '${plan.pages}/${plan.target} pages (line tonight: ${plan.line}; '
        'carried debt ${plan.carriedDebt}; '
        '${credit == 0 ? '' : 'carried credit $credit; '}'
        'books finished ${pace.finishedBooks})';
  }

  String get _debtLine =>
      'Debt: ${pace.unplaced} pages no day left can hold, carried into next '
      'month';

  String get _todayLine {
    final read = pace.pagesToday;
    if (sickToday) {
      final earned = pace.bonus
          ? 'bonus earned'
          : '${pace.bonusAt} earn the +1h';
      return 'Today is ${focus == null ? 'a sick day' : 'a focus day ($focus)'}'
          ': no pages asked, its share moves to the days left '
          '($read read; $earned)';
    }
    if (pace.required == 0 && pace.bonus) {
      return 'Today asks no pages: the +1h bonus is granted without reading';
    }
    return "Today: $read/${pace.required} pages, today's requirement "
        '(${pace.bonus ? 'bonus earned' : 'reaching it earns the +1h bonus'})';
  }
}

String _dayAndTime(Moment at) {
  final here = at.at.toLocal();
  return '${weekdayNames[here.weekday - 1]} ${_time(here)}';
}
