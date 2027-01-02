/// The rules as numbers, each in one place. The plan's own are in
/// `readingRules`; what each means is in `book_guard/_constants.py`.
library;

import 'package:book_guard/pace.dart';

/// No lock and no debt before this day.
final DateTime gateStart = utcDay(2026, 10, 1);

/// From this day no check page is asked for.
final DateTime checkDrop = utcDay(2026, 11, 27);

/// From this time of day the day's own number locks the PC until it is read.
const lockSlot = Duration(hours: 11);

/// Before the resplit: pages in a day that open the lock.
const dailyPassPages = 20;

/// A session faster than this is no reading.
const minSecondsPerPage = 35;

/// A stop on the start page sooner than this is the start taken again.
const retakeTime = Duration(seconds: 50);

/// The longest session.
const maxSession = Duration(hours: 6);

/// A photo that comes later than this after it was taken is no proof.
const maxUploadDelay = Duration(days: 7);

/// How long a summary waits for a grader before it counts without one.
const graderGrace = Duration(minutes: 5);

/// Before the switch: the session that earned the hour.
const bonusPages = 15;

/// Before the switch: its minutes.
const bonusMinutes = 15;

/// Before the switch: the smaller one, for a reader on the pace line.
const paceBonusPages = 10;

/// Before the switch: its minutes.
const paceBonusMinutes = 10;

/// Escapes in a month.
const escapesPerMonth = 2;

/// What an escape makes you type.
const escapePhrase =
    'I am skipping my reading today and I accept that the pages still count '
    'against this month';

/// The place among the locks: after the workout lock, before all others.
const lockRank = 175;

/// A photo that changed less than this ago may still be on its way.
const uploadSettle = Duration(seconds: 5);

/// The longest call of Claude.
const claudeTimeout = Duration(seconds: 60);

/// The plan's constants, as `pace_inputs.rules` holds them too.
final readingRules = PlanRules(
  paceStart: utcDay(2026, 10, 2),
  monthlyGoalStart: utcDay(2026, 10, 1),
  monthlyPages: 1000,
  monthlyGoals: const {
    // 10000 pages over 365 days, by the days of the month, rounded down.
    '2026-10': 10000 * 31 ~/ 365,
    '2026-11': 10000 * 30 ~/ 365,
    '2026-12': 10000 * 31 ~/ 365,
  },
  quotaSwitch: utcDay(2026, 10, 12),
  resplit: defaultResplit,
  bank: defaultBank,
  workdayPages: 20,
  offdayPages: 40,
  workdays: const {1, 2, 3},
  midweekDays: const {1, 2, 3},
  weekendDays: const {5, 6},
  midweekWeight: 15,
  edgeWeight: 30,
  weekendWeight: 50,
  weekendCap: 60,
);
