/// Who earns the hour of the day, and the rows that say so.
///
/// screen-locker and steam-backlog-enforcer read only `bonus` = `1` on a
/// credit row, so the rule is here. A row is signed and never changed: a
/// credit that earns the hour later gets a row of its own without pages.
library;

import 'package:book_guard/pace.dart';
import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/books.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/moment.dart';
import 'package:book_guard_pc/src/pace.dart';
import 'package:book_guard_pc/src/write_lock.dart';

/// The rule of the hour.
extension Bonus on Ledger {
  /// Whether [credit] brings its day to the number of the day. This ledger is
  /// all but [credit]. A day gives one hour, and a row without pages none.
  Future<bool> earns(Entry credit, DayPools pools) async {
    final day = parseDay(credit.day);
    if (credit.amount <= 0 || day == null || hasBonus(day)) return false;
    final pages = credit.amount + _pagesOn(credit.day);
    return pages >= requirementOf(day, await pools.around(day));
  }

  int _pagesOn(String day) =>
      ofKind(Kind.credit)
          .where((row) => row.day == day)
          .fold(0, (sum, row) => sum + row.amount);
}

/// Writes the rows of the hour.
extension BonusRows on BookHome {
  /// Gives the hour to each credit that earns it by now and has none. Returns
  /// the new rows; with [dryRun] nothing is written.
  Future<List<Entry>> regrant(DayPools pools, {bool dryRun = false}) =>
      exclusive(dataFolder, () async {
        final all = ledger.load();
        final done = <String>{};
        final granted = <Entry>[];
        for (final credit in all.ofKind(Kind.credit)) {
          final pages = countOf(credit.detail, 'pages');
          final minutes = countOf(credit.detail, 'minutes');
          if (done.contains(credit.day) ||
              pages == null ||
              minutes == null ||
              credit.day.compareTo(isoDay(readingRules.quotaSwitch)) < 0) {
            continue;
          }
          final others = Ledger([
            for (final row in all.entries)
              if (!identical(row, credit)) row,
          ]);
          if (credit.detail['bonus'] == '1' ||
              !await others.earns(credit, pools)) {
            continue;
          }
          done.add(credit.day);
          granted.add(_grantOf(credit, pages, minutes));
        }
        if (!dryRun) granted.forEach(ledger.append);
        return granted;
      });

  /// Gives the hour of today if the day asks no pages, once. Returns the row,
  /// or null if there is none to give.
  ///
  /// A sick day is judged by the number it would have had, so to be sick gives
  /// no hour.
  Future<Entry?> autoGrant(DayPools pools, {bool dryRun = false}) =>
      exclusive(dataFolder, () async {
        final now = Moment.utc(clock());
        final day = now.localDay;
        final all = ledger.load();
        if (all.hasBonus(day) ||
            all.requirementOf(day, await pools.around(day)) > 0) {
          return null;
        }
        final grant = Entry(
          id: 'bonus:auto:${isoDay(day)}',
          kind: Kind.credit,
          day: isoDay(day),
          detail: {
            'isbn': '',
            'title': '',
            'pages': '0',
            'minutes': '0',
            'ended_at': '${now.epochSeconds}',
            'bonus': '1',
            'graded': '1',
            'auto': '1',
            'feedback':
                'Today asks no pages (a free day, or reading ahead already '
                'covered it): the hour is granted without reading.',
          },
        );
        if (!dryRun) ledger.append(grant);
        return grant;
      });

  /// Writes down how far [day] is read, for a later version that pays the hour
  /// in parts. No decision reads it. The caller holds the write lock.
  ///
  /// It never throws: the credit before it is written already, and it is what
  /// counts.
  Future<void> recordProgress(DateTime day, DayPools pools) async {
    try {
      final all = ledger.load();
      final target = all.requirementOf(day, await pools.around(day));
      final name = isoDay(day);
      final pages = all._pagesOn(name);
      final done = pages < target ? pages : target;
      if (done <= 0) return;
      ledger.append(
        Entry(
          id: '${Kind.progress}:$name:$done:$target',
          kind: Kind.progress,
          day: name,
          detail: {
            'source': 'reading',
            'for_day': name,
            'done': '$done',
            'target': '$target',
          },
        ),
      );
    } on Object catch (error) {
      warn('progress row for $day not written; the credit stands ($error)');
    }
  }
}

Entry _grantOf(Entry credit, int pages, int minutes) => Entry(
  id: 'bonus:${credit.id}',
  kind: Kind.credit,
  day: credit.day,
  detail: {
    'isbn': credit.detail['isbn'] ?? '',
    'title': credit.detail['title'] ?? '',
    'pages': '0',
    'minutes': '$minutes',
    'ended_at': credit.detail['ended_at'] ?? '',
    'bonus': '1',
    'graded': credit.detail['graded'] ?? '1',
    'grant_of': credit.id,
    'feedback':
        'Bonus re-evaluated under the current rule for $pages pages / '
        '$minutes min; no pages added.',
  },
);
