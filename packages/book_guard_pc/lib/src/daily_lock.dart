/// Whether the day locks: yesterday's number, and from 11:00 today's.
library;

import 'package:book_guard_pc/src/pace.dart';

/// Whether to lock, and why.
typedef LockVerdict = ({bool locked, String reason});

/// The verdict on [pace].
///
/// A day that missed its number locks the next one, until the line is reached.
/// [afterSlot] says that it is past 11:00: then a number that is not read yet
/// locks too, even after a kept day. An escape opens the whole day.
LockVerdict dailyLock(
  Pace pace, {
  required bool keptYesterday,
  required bool sick,
  required bool free,
  required bool escaped,
  bool afterSlot = false,
}) {
  LockVerdict open(String reason) => (locked: false, reason: reason);
  if (sick) return open('today is a sick day');
  if (free) return open('today is a free day');
  const skipped = "today's lock was skipped with the escape hatch";
  if (afterSlot && !pace.kept) {
    if (escaped) return open(skipped);
    final short = _pages(pace.required - pace.pagesToday);
    return (
      locked: true,
      reason: "today's count unread at 11:00; $short open it",
    );
  }
  final short = _pages(pace.behind);
  if (pace.behind == 0) return open('on pace');
  if (keptYesterday) return open('$short to stay on pace');
  if (escaped) return open(skipped);
  return (locked: true, reason: 'yesterday was behind pace; $short open it');
}

String _pages(int count) =>
    '$count more ${count == 1 ? 'page' : 'pages'} today';
