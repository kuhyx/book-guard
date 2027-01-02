/// The state as icons and numbers, for the lock window, the terminal and the
/// notification. None of them shows a sentence; the text with words is in
/// `render.dart`.
library;

import 'dart:math';

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';

/// An icon that stands for a thing or a state.
enum Picto {
  /// A book.
  book('📖', toast: 'x-office-document'),

  /// Take a photo.
  camera('📷', toast: 'camera-photo'),

  /// Write a summary.
  pencil('✎', toast: 'document-edit'),

  /// The PC locks.
  lock('🔒'),

  /// It does not.
  unlock('🔓'),

  /// Done.
  ok('✓'),

  /// Not done.
  no('✗'),

  /// Read too fast to count.
  fast('≫'),

  /// Read in the app in the same hours.
  overlap('⧉'),

  /// A day that asks nothing.
  sick('✚'),

  /// Once more.
  retry('↻'),

  /// A failure.
  warn('⚠'),

  /// The month.
  month('▦'),

  /// The day.
  day('☀'),

  /// Pages behind the plan.
  debt('▼'),

  /// The way out without reading.
  escape('⎋'),

  /// The night.
  moon('☾'),

  /// Turn the PC off.
  end('⏻');

  new(this.glyph, {this.toast = ''});

  /// The sign of it in a terminal.
  final String glyph;

  /// Its name in the icon theme of the desktop; only what can be a chore.
  final String toast;
}

/// A count against a total.
typedef Gauge = ({Picto icon, int value, int total, int? mark, bool done});

/// Something to do: an icon, a number, and maybe a second icon.
typedef Chore = ({Picto icon, String number, Picto? badge});

/// A session in one row: its pages, its size, when, and how it stands.
typedef SessionRow = ({String pages, String size, String when, Picto mark});

/// The name of the month of [day], as `2026-12`.
String monthName(DateTime day) => isoDay(day).substring(0, 7);

const Map<String, Picto> _marks = {
  SessionState.needsQuiz: Picto.pencil,
  SessionState.tooFast: Picto.fast,
  ViewStatus.credited: Picto.ok,
  ViewStatus.overlap: Picto.overlap,
};

const _cells = 12;

String _span(Session session) =>
    '${session.estimated ? '≈' : ''}${session.start.page}-${session.shownEnd}';

/// The session of [view] as a row.
SessionRow sessionRow(SessionView view) {
  final session = view.session;
  final here = session.startedAt.at.toLocal();
  String two(int value) => '$value'.padLeft(2, '0');
  return (
    pages: _span(session),
    size: '▤${session.pages} ◷${session.minutes}',
    when:
        '${two(here.day)}.${two(here.month)} '
        '${two(here.hour)}:${two(here.minute)}',
    mark: _marks[view.status] ?? Picto.no,
  );
}

/// The session of [view] as a line: `18-20 ▤3 ◷20 15.10 09:28 ✎`.
String sessionGlyphs(SessionView view) {
  final row = sessionRow(view);
  return '${row.pages} ${row.size} ${row.when} ${row.mark.glyph}';
}

/// A book as a line, with its last page.
String bookGlyphs(Book book) =>
    '${Picto.ok.glyph} ${Picto.book.glyph} ${book.label}${_last(book)}';

String _last(Book? book) => switch (book?.pages) {
  null || 0 => '',
  final pages => ' ▤$pages',
};

/// A bar of twelve cells, with a line at [mark].
String meterText(int value, int total, int? mark) {
  if (total == 0) return '░' * _cells;
  final filled = max(0, min(_cells, _nearest(_cells * value, total)));
  final bar = '█' * filled + '░' * (_cells - filled);
  if (mark == null) return bar;
  final at = min(_cells - 1, _nearest(_cells * mark, total));
  return bar.replaceRange(at, at + 1, '│');
}

// The nearest whole number of [value] / [total]; a half goes to the even one.
int _nearest(int value, int total) {
  final whole = value ~/ total;
  final twice = 2 * (value % total);
  final up = twice > total || (twice == total && whole.isOdd);
  return up ? whole + 1 : whole;
}

String _choreText(Chore chore) => [
  chore.icon.glyph,
  chore.number,
  if (chore.badge case final badge?) badge.glyph,
].join(' ');

/// What every surface without words shows.
extension Pictos on Snapshot {
  /// The counts: the month, the day, and what is missing.
  List<Gauge> get gauges {
    final Pace(:plan, :pagesToday, :required, :bonus, :behind) = pace;
    return [
      (
        icon: Picto.month,
        value: plan.pages,
        total: plan.target,
        mark: plan.line,
        done: behind == 0,
      ),
      if (sickToday)
        (icon: Picto.sick, value: pagesToday, total: 0, mark: null, done: bonus)
      else if (required != 0)
        (
          icon: Picto.day,
          value: pagesToday,
          total: required,
          mark: null,
          done: bonus,
        ),
      if (behind != 0)
        (
          icon: Picto.debt,
          value: behind,
          total: behind,
          mark: null,
          done: false,
        ),
    ];
  }

  /// What to do, the most urgent first.
  List<Chore> get chores => [
    for (final view in awaitingQuiz)
      (
        icon: Picto.pencil,
        number: _span(view.session),
        badge: view.verdicts.isEmpty ? null : Picto.retry,
      ),
    if (openStart case final start?)
      (icon: Picto.book, number: '${start.page}→', badge: Picto.camera),
    if (book == null) (icon: Picto.book, number: '?', badge: null),
  ];

  /// The state for a terminal, with the last [recent] sessions.
  List<String> glyphLines({int recent = 6}) {
    final state = verdict.locked ? Picto.lock : Picto.unlock;
    final title = '${book?.label ?? '?'}${_last(book)}';
    final left = '●' * escapesLeft + '○' * (escapesPerMonth - escapesLeft);
    return [
      '${state.glyph} ${Picto.book.glyph} $title',
      for (final gauge in gauges) _gaugeText(gauge),
      '${Picto.escape.glyph} $left',
      for (final chore in chores) _choreText(chore),
      for (final view in sessions.skip(max(0, sessions.length - recent)))
        '  ${sessionGlyphs(view)}',
    ];
  }

  String _gaugeText(Gauge gauge) {
    final (:icon, :value, :total, :mark, :done) = gauge;
    return [
      icon.glyph,
      if (icon == Picto.month) monthName(today),
      meterText(value, total, mark),
      '$value/$total',
      if (mark != null) '│$mark',
      if (done) Picto.ok.glyph,
    ].join(' ');
  }

  /// The notification: a line for each chore; empty if there is none.
  String get toastBody => chores.map(_choreText).join('\n');

  /// The icon of the first chore.
  String get toastIcon => chores.firstOrNull?.icon.toast ?? '';
}
