/// Days, and the plan's constants as the PC sends them (`pace_inputs.rules`).
///
/// Port of `book_guard/_constants.py` + `_quotas.py`'s weekday classes. Days
/// are UTC midnights so adding one never meets a DST hour; weekdays in the
/// rules are Python's (Mon 0 .. Sun 6), Dart's `weekday` is Mon 1 .. Sun 7.
library;

/// The UTC midnight of [y]-[m]-[d] (out-of-range days roll over).
DateTime utcDay(int y, int m, int d) => DateTime.utc(y, m, d);

/// [day] moved by [n] days.
DateTime addDays(DateTime day, int n) =>
    DateTime.utc(day.year, day.month, day.day + n);

final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// `YYYY-MM-DD` as a day; null when malformed, or no day of the calendar.
DateTime? parseDay(String text) {
  final match = _isoDay.firstMatch(text);
  if (match == null) return null;
  final [y, m, d] = [
    for (final at in const [1, 2, 3]) int.parse(match[at]!),
  ];
  final day = utcDay(y, m, d);
  return day.month == m && day.day == d ? day : null;
}

/// [day] as `YYYY-MM-DD`.
String isoDay(DateTime day) => day.toIso8601String().substring(0, 10);

/// Python's `date.weekday()`: Mon 0 .. Sun 6.
int pyWeekday(DateTime day) => day.weekday - 1;

/// The first of [day]'s month.
DateTime monthStart(DateTime day) => DateTime.utc(day.year, day.month);

/// The first of the month after [first]'s.
DateTime nextMonth(DateTime first) => DateTime.utc(first.year, first.month + 1);

/// Every day from [first] to [last], both included.
List<DateTime> daySpan(DateTime first, DateTime last) => [
  for (var d = first; !d.isAfter(last); d = addDays(d, 1)) d,
];

/// Every day of [first]'s month.
List<DateTime> monthDays(DateTime first) =>
    daySpan(monthStart(first), addDays(nextMonth(monthStart(first)), -1));

/// `_constants.RESPLIT_DATE`, for a PC whose rules do not send `resplit`.
final DateTime defaultResplit = utcDay(2026, 10, 18);

/// `_constants.BANK_DATE`, for a PC whose rules do not send `bank`.
final DateTime defaultBank = utcDay(2026, 12, 10);

/// The plan's constants.
class PlanRules {
  /// Creates the rules.
  const new({
    required this.paceStart,
    required this.monthlyGoalStart,
    required this.monthlyPages,
    required this.quotaSwitch,
    required this.resplit,
    required this.bank,
    required this.workdayPages,
    required this.offdayPages,
    required this.workdays,
    required this.midweekDays,
    required this.weekendDays,
    required this.midweekWeight,
    required this.edgeWeight,
    required this.weekendWeight,
    required this.weekendCap,
    this.monthlyGoals = const {},
  });

  /// Parses `pace_inputs.rules`; null when anything is missing.
  static PlanRules? fromJson(Map<String, dynamic> json) {
    DateTime? day(String key) => parseDay('${json[key] ?? ''}');
    int? whole(String key) => json[key] is int ? json[key] as int : null;
    Set<int>? days(String key) => json[key] is List
        ? {
            for (final d in json[key] as List)
              if (d is int) d,
          }
        : null;
    final (paceStart, goal, change) = (
      day('pace_start'),
      day('monthly_goal_start'),
      day('quota_switch'),
    );
    final numbers = [
      for (final k in const [
        'monthly_pages',
        'workday_pages',
        'offday_pages',
        'midweek_weight',
        'edge_weight',
        'weekend_weight',
        'weekend_cap',
      ])
        whole(k),
    ];
    final (work, mid, end) = (
      days('workdays'),
      days('midweek_days'),
      days('weekend_days'),
    );
    // Optional: the PC's rules predate the key; its constant is the default.
    final resplit = json.containsKey('resplit')
        ? day('resplit')
        : defaultResplit;
    if (paceStart == null || goal == null || change == null) return null;
    final bank = json.containsKey('bank') ? day('bank') : defaultBank;
    if (resplit == null || bank == null) return null;
    if (work == null || mid == null || end == null || numbers.contains(null)) {
      return null;
    }
    final [monthly, workday, offday, midW, edgeW, endW, cap] = [
      for (final n in numbers) n!,
    ];
    // Optional: older rules have no goals; an entry that is not an int is
    // skipped.
    final goalsJson = json['monthly_goals'];
    final goals = <String, int>{
      if (goalsJson is Map)
        for (final e in goalsJson.entries)
          if (e.key is String && e.value is int)
            e.key as String: e.value as int,
    };
    return PlanRules(
      paceStart: paceStart,
      monthlyGoalStart: goal,
      monthlyPages: monthly,
      monthlyGoals: goals,
      quotaSwitch: change,
      resplit: resplit,
      bank: bank,
      workdayPages: workday,
      offdayPages: offday,
      workdays: work,
      midweekDays: mid,
      weekendDays: end,
      midweekWeight: midW,
      edgeWeight: edgeW,
      weekendWeight: endW,
      weekendCap: cap,
    );
  }

  /// The first day with a page quota.
  final DateTime paceStart;

  /// The first month at [monthlyPages].
  final DateTime monthlyGoalStart;

  /// Each month's goal before the year's carry, unless [monthlyGoals] names it.
  final int monthlyPages;

  /// The goals of the months that differ from [monthlyPages]: `yyyy-MM` to
  /// pages (the pool months, `pace_inputs.rules.monthly_goals`).
  final Map<String, int> monthlyGoals;

  /// [month]'s goal before the year's carry: its entry in [monthlyGoals],
  /// else [monthlyPages].
  int goalOf(DateTime month) =>
      monthlyGoals['${month.year}-${month.month.toString().padLeft(2, '0')}'] ??
      monthlyPages;

  /// The first day of the 15:30:50 plan.
  final DateTime quotaSwitch;

  /// The first morning re-split: from it each morning splits what is left
  /// of the month over the days left, and that share is the day's number.
  final DateTime resplit;

  /// The first day whose pages read past its number are banked: they pay
  /// the next days' numbers in order, a whole day before the one after.
  final DateTime bank;

  /// Before the switch: a workday's weight.
  final int workdayPages;

  /// Before the switch: a Fri-Mon day's weight.
  final int offdayPages;

  /// Before the switch: the light days (Python weekdays).
  final Set<int> workdays;

  /// Tue-Thu (Python weekdays).
  final Set<int> midweekDays;

  /// Sat, Sun (Python weekdays).
  final Set<int> weekendDays;

  /// From the switch: a Tue-Thu day's weight.
  final int midweekWeight;

  /// From the switch: a Mon/Fri day's weight.
  final int edgeWeight;

  /// From the switch: a Sat/Sun day's weight.
  final int weekendWeight;

  /// No Sat/Sun asks more than this.
  final int weekendCap;

  /// Sat or Sun.
  bool isWeekend(DateTime day) => weekendDays.contains(pyWeekday(day));

  /// Before the switch: a light day.
  bool isWorkday(DateTime day) => workdays.contains(pyWeekday(day));

  /// From the switch: a counted day's weight.
  int weight(DateTime day) => isWeekend(day)
      ? weekendWeight
      : midweekDays.contains(pyWeekday(day))
      ? midweekWeight
      : edgeWeight;
}
