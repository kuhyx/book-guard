/// Where the month stands, from the ledger and the days off alone.
///
/// The plan itself is `package:book_guard/pace.dart`, which the app runs too.
/// Nothing here is stored.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';

/// The days that ask nothing.
class DaysOff {
  /// Creates it.
  const new({this.free = const {}, this.sick = const {}});

  /// Free days: the plan leaves them out.
  final Set<DateTime> free;

  /// Sick days that do not keep the reading, and days of a focus project:
  /// their pages go to the days left.
  final Set<DateTime> sick;

  /// Whether [day] is a free one.
  bool isFree(DateTime day) => free.contains(day);

  /// The same without the sick [day].
  DaysOff well(DateTime day) =>
      DaysOff(free: free, sick: sick.difference({day}));
}

/// The position on one day.
///
/// From the resplit on a day asks one number, and no day takes a debt on top.
class Pace {
  const new _({
    required this.plan,
    required this.pagesToday,
    required this.daysLeft,
    required this.finishedBooks,
    required this.bonus,
    required this.bonusAt,
    required this.unplaced,
  });

  /// The plan's numbers.
  final DayPace plan;

  /// The pages credited on the day.
  final int pagesToday;

  /// The days left in the month that ask pages, the day itself too.
  final int daysLeft;

  /// The books that were finished in the month.
  final int finishedBooks;

  /// Whether a credit of the day carries the hour already.
  final bool bonus;

  /// The pages that earn the hour: the day's number. On a sick day it is the
  /// number that the day would have had.
  final int bonusAt;

  /// The debt that no day left can hold: the next month takes it.
  final int unplaced;

  /// The day's number.
  int get required => plan.required;

  /// The pages short of the line.
  int get behind => plan.behind;

  /// Whether the day's number was read, or the hour was given for it.
  bool get kept => bonus || pagesToday >= required;

  /// Whether the day has the pages that opened the lock before the resplit;
  /// the app still shows them.
  bool get passedToday => pagesToday >= dailyPassPages;
}

/// The position of a ledger.
extension PaceOfLedger on Ledger {
  /// The position on [today].
  Pace pace(DateTime today, DaysOff off) {
    final (pace: plan, plan: full, :month) = computeMonth(
      readingRules,
      creditsByDay,
      today,
      off.isFree,
      sick: off.sick,
      eased: easedDays,
    );
    return Pace._(
      plan: plan,
      pagesToday: month.pagesOn[today] ?? 0,
      daysLeft: [
        for (final day in month.counted)
          if (!day.isBefore(today) && !off.sick.contains(day)) day,
      ].length,
      finishedBooks: _finishedIn(today),
      bonus: hasBonus(today),
      bonusAt: off.sick.contains(today)
          ? pace(today, off.well(today)).required
          : plan.required,
      unplaced: full.unspread.ceil(),
    );
  }

  /// The pages that earn the hour of [day], by the credits before it.
  int requirementOf(DateTime day, DaysOff off) =>
      Ledger(_before(day)).pace(day, off).bonusAt;

  /// Whether a credit of [day] carries the hour.
  bool hasBonus(DateTime day) =>
      ofKind(Kind.credit)
          .any((row) => row.day == isoDay(day) && row.detail['bonus'] == '1');

  /// The pages credited on each day.
  Map<DateTime, int> get creditsByDay {
    final pages = <DateTime, int>{};
    for (final row in ofKind(Kind.credit)) {
      final day = parseDay(row.day);
      if (day == null) {
        throw FormatException('the credit ${row.id} has no real day', row.day);
      }
      pages.update(day, (sum) => sum + row.amount, ifAbsent: () => row.amount);
    }
    return pages;
  }

  /// The pages taken off the number of a day. A row with no real day, or with
  /// no pages, takes nothing off.
  Map<DateTime, int> get easedDays {
    final pages = <DateTime, int>{};
    for (final row in ofKind(Kind.ease)) {
      final day = parseDay(row.day);
      if (day == null || row.amount <= 0) continue;
      pages.update(day, (sum) => sum + row.amount, ifAbsent: () => row.amount);
    }
    return pages;
  }

  List<Entry> _before(DateTime day) => [
    for (final row in entries)
      if (row.kind != Kind.credit || row.day.compareTo(isoDay(day)) < 0) row,
  ];

  int _finishedIn(DateTime day) {
    final last = {
      for (final book in books)
        if (book.pages case final pages? when pages > 0) book.isbn: pages,
    };
    final month = isoDay(day).substring(0, 7);
    return ofKind(Kind.credit).where((row) {
      final pages = last[row.detail['isbn'] ?? ''];
      final end = countOf(row.detail, 'end_page');
      return row.day.startsWith(month) &&
          pages != null &&
          end != null &&
          end >= pages;
    }).length;
  }
}
