/// Which days ask no reading: the only place that reads the shared pools.
///
/// A pool that cannot be read has no days in it: then the lock applies.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:focus_project/focus_project.dart';
import 'package:freedays/day_pool.dart' show hasState;
import 'package:freedays/freedays.dart';
import 'package:gatelock/gatelock.dart' show GateLog, warnOnStderr;
import 'package:sickdays/sickdays.dart';

/// Days looked at on each side: the month and its neighbours.
const _reach = 62;

/// The free days, the sick days and the focus projects.
class DayPools {
  /// Creates it; a test passes its own pools.
  new({
    FreeDays? free,
    SickDays? sick,
    FocusProjects? focus,
    GateLog warn = warnOnStderr,
  }) : free = free ?? FreeDays(log: warn),
       sick = sick ?? SickDays(log: warn),
       focus = focus ?? FocusProjects(log: warn);

  /// The free days.
  final FreeDays free;

  /// The sick days.
  final SickDays sick;

  /// The focus projects.
  final FocusProjects focus;

  /// The days off, as the plan of [day] needs them.
  Future<DaysOff> around(DateTime day) async {
    final free = await this.free.pool.read();
    return DaysOff(
      free: {
        for (final MapEntry(key: name, value: record) in free.entries)
          if (hasState(record, 'free')) ?parseDay(name),
      },
      sick: {
        ...await _sickDays(),
        for (var at = -_reach; at <= _reach; at++)
          if (_focused(addDays(day, at))) addDays(day, at),
      },
    );
  }

  /// The name of the focus project that takes the place of reading on [day].
  /// Null without one, and on a sick day, which has its own text.
  Future<String?> focusName(DateTime day) async {
    if ((await _sickDays()).contains(day) || !_focused(day)) return null;
    return focus.active(_poolDay(day))?.name ?? 'focus project';
  }

  // A sick day that keeps the reading is a day as any other.
  Future<Set<DateTime>> _sickDays() async => {
    for (final entry in await sick.sickDays())
      if (!entry.keep.contains(Locker.book))
        utcDay(entry.day.year, entry.day.month, entry.day.day),
  };

  bool _focused(DateTime day) => focus.standsDown('book', _poolDay(day));
}

Day _poolDay(DateTime day) => Day(day.year, day.month, day.day);
