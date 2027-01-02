/// What any day asks, as text: one day in full, or a row for each day.
///
/// A day before the quotas asked nothing: it shows the rule of that time and
/// the pages credited on it.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/render.dart';
import 'package:python_compat/python_compat.dart';

const _oldRule =
    'Old rule: $bonusPages pages + $bonusMinutes min '
    '($paceBonusPages + $paceBonusMinutes when on pace)';

final _simulation = RegExp(r'^([+-]?\d+)(?:@(\d{4}-\d{2}-\d{2}))?$');

String _signed(int count) => count < 0 ? '$count' : '+$count';

/// Reads `-20@2026-10-16`, `+15` or `5`; the day is [today] if none is named.
/// Throws a [FormatException].
PaceSimulation parseSimulation(String text, DateTime today) {
  final match = _simulation.firstMatch(pythonStrip(text));
  if (match == null) {
    throw FormatException(
      'expected ±N[@YYYY-MM-DD], got ${pythonReprOf(text)}',
    );
  }
  final name = match[2];
  final day = name == null ? today : parseDay(name);
  if (day == null) throw FormatException('no such day: $name');
  if (day.isBefore(today)) {
    throw FormatException(
      'a simulation starts today or later, not ${isoDay(day)}',
    );
  }
  return (day: day, delta: int.parse(match[1]!));
}

/// The line above the days of a simulation.
String simulationLine(PaceSimulation sim) =>
    'Simulation: ${_signed(sim.delta)} pages on ${isoDay(sim.day)}';

/// The text of a day. [focus] is the project that takes the place of reading.
extension DayText on DayView {
  String get _name => '${weekdayNames[day.weekday - 1]} ${isoDay(day)}';

  String _off(String? focus) =>
      focus == null ? 'sick day' : 'focus day ($focus)';

  String get _assumed {
    if (simulated != 0) {
      return ' (simulated: $assumed read, ${_signed(simulated)})';
    }
    return switch (kind) {
      DayKind.future => ' (assumed $assumed read)',
      DayKind.today when assumed != credited =>
        ' (projection assumes $assumed)',
      _ => '',
    };
  }

  /// One line, for a week or a month.
  String row(String? focus) {
    final head = '$_name  ${kind.name.padRight(6)}';
    if (beforeQuotas) return '$head  no quota yet, read $credited';
    if (free) return '$head  free day, read $credited$_assumed';
    if (sick) return '$head  ${_off(focus)}, read $credited$_assumed';
    if (oldRule) return '$head  old rule (15+15 / 10+10), read $credited';
    final ahead = kind == DayKind.future;
    final read = ahead ? '' : '  read ${'$credited'.padLeft(3)}';
    final met = !ahead && credited >= required ? '  met' : '';
    return '$head  needs ${'$required'.padLeft(3)}$read$met$_assumed';
  }

  /// All about the day.
  List<String> detail(String? focus) {
    final when = switch (kind) {
      DayKind.past => 'as it stood that morning',
      DayKind.today => 'live',
      DayKind.future => 'projected: every day before it meets its requirement',
    };
    final head = '$_name (${kind.name}, $when)';
    if (beforeQuotas) {
      final first = isoDay(readingRules.paceStart);
      return [head, '  no page quota before $first'];
    }
    if (oldRule) {
      return [head, '  $_oldRule; credited that day: $credited pages'];
    }
    final DayPace(:owed) = pace;
    final got = kind == DayKind.future ? '' : '; credited $credited';
    return [
      head,
      if (free)
        '  free day: asks nothing'
      else if (sick)
        _sickLine(focus)
      else
        '  requirement: $required pages$got$_assumed',
      _monthLine,
      if (pace.carriedDebt != 0 || pace.carriedCredit != 0) _carriedLine,
      if (owed.perDay != 0 || owed.unplaced != 0) _debtLine,
    ];
  }

  String _sickLine(String? focus) =>
      '  ${_off(focus)}: asks nothing, its share moves to the days left '
      '(reading $bonusAt pages still earns the +1h)';

  String get _monthLine {
    final DayPace(:month, :target, :line, :pages, :behind) = pace;
    return '  ${monthNames[month.month - 1]} ${month.year}: target $target, '
        'line at the start of the day $line, read $pages'
        '${behind == 0 ? ' (on pace)' : ' ($behind behind)'}';
  }

  String get _carriedLine =>
      '  carried from earlier months: debt ${pace.carriedDebt}, '
      'credit ${pace.carriedCredit}';

  String get _debtLine =>
      '  debt: up to ${pace.owed.perDay}/day over ${pace.owed.days} '
      'weekend days; ${pace.owed.unplaced} carried into next month';
}
