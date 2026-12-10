/// Port of `book_guard/_resplit.py`: from the resplit, each morning splits
/// what is left of the month over the days left.
library;

import 'package:book_guard_app/src/pace/month_plan.dart';
import 'package:book_guard_app/src/pace/quotas.dart';
import 'package:book_guard_app/src/pace/rational.dart';
import 'package:book_guard_app/src/pace/rules.dart';

/// From [start] through [until]: each morning splits what is left.
///
/// What is left is the target net of carried credit, less the pages read
/// before that morning; it is split by weight over the counted days from
/// that morning on that are not sick (weekends capped), and the morning's
/// own share is the day's requirement. A sick day asks nothing and has no
/// weight, so the days left carry its share; what the old rules excused
/// before [start] is owed again. Each day then absorbs
/// its own deviation ([MonthPlan.extra]: read minus asked), so the line at
/// every morning is exactly the pages read. An eased day ([MonthInput.eased])
/// asks its share less the eased pages; the next morning's split owes them to
/// the days left. The days after [until] keep the
/// last morning's split. Mid-month the old plan's line meets the pages at
/// [start] the same way, on the day before it.
///
/// From [bank] (null: never) the pages read past a day's number are banked:
/// the next mornings split as if they were not read, and the bank pays the
/// shares in order ([_draw]) -- a day it covers whole asks 0. A month that
/// banks from its first day opens its bank with the carried credit.
void resplitMornings(
  MonthPlan plan,
  MonthInput m,
  PlanRules rules,
  DateTime start,
  DateTime until, {
  DateTime? bank,
}) {
  plan.resplit = start;
  var read = m.pagesOn.entries
      .where((e) => e.key.isBefore(start))
      .fold(0, (sum, e) => sum + e.value);
  if (start != m.days.first) {
    final line = plan.lineBefore(start);
    final before = addDays(start, -1);
    plan.extra[before] =
        (plan.extra[before] ?? Rational.zero) + Rational.of(read) - line;
  }
  plan.quotas.removeWhere((d, _) => !d.isBefore(start));
  plan.excused.clear();
  final net = Rational.of(m.target) - m.credit;
  // The whole month banks: the carried credit is its opening bank.
  var banked = bank != null && !bank.isAfter(start) && start == m.days.first
      ? m.credit
      : Rational.zero;
  var quotas = <DateTime, Rational>{};
  for (final day in daySpan(start, until).where(m.days.contains)) {
    final left = net - Rational.of(read);
    final rest = m.counted
        .where((d) => !d.isBefore(day) && !m.sick.contains(d))
        .toList();
    final (shares, unspread) = split(
      rules,
      maxQ(left + banked, Rational.zero),
      rest,
    );
    final (morning, owed) = _draw(shares, unspread, banked);
    quotas = morning;
    plan
      ..unspread = owed
      ..leftover = maxQ(-left, Rational.zero);
    var ask = quotas[day] ?? Rational.zero;
    banked -= (shares[day] ?? Rational.zero) - ask;
    final eased = minQ(Rational.of(m.eased[day] ?? 0), ask);
    if (!eased.isZero) {
      ask -= eased;
      quotas[day] = ask;
      if (day == until) {
        // The last known day reads its eased number; the days after owe
        // the rest, or the target would shrink by the eased pages. Only a
        // day the bank did not cover asks: none is left after it.
        final (later, owed) = split(
          rules,
          left - ask,
          rest.where((d) => d.isAfter(day)).toList(),
        );
        quotas = {day: ask, ...later};
        plan.unspread = owed;
      }
    }
    if (quotas.containsKey(day)) plan.quotas[day] = ask;
    final pages = m.pagesOn[day] ?? 0;
    if (day.isBefore(until)) {
      plan.extra[day] = Rational.of(pages) - ask;
      if (bank != null && !day.isBefore(bank)) {
        banked += maxQ(Rational.of(pages) - ask, Rational.zero);
      }
    }
    read += pages;
  }
  plan.quotas.addAll({
    for (final e in quotas.entries)
      if (e.key.isAfter(until)) e.key: e.value,
  });
}

/// The bank pays [shares] day by day in order, then what found no day.
///
/// A day the bank covers whole asks 0 and the rest goes on to the next day.
/// With nothing banked the shares come back unchanged.
(Quotas, Rational) _draw(Quotas shares, Rational unspread, Rational banked) {
  final quotas = <DateTime, Rational>{};
  var left = banked;
  for (final day in shares.keys.toList()..sort()) {
    final paid = minQ(left, shares[day]!);
    quotas[day] = shares[day]! - paid;
    left -= paid;
  }
  return (quotas, maxQ(unspread - left, Rational.zero));
}
