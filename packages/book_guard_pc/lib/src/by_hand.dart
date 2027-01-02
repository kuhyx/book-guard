/// What only the owner can do, from the terminal: credit a session without
/// the grader, and add the stop page to sessions of the old count.
///
/// No request of the app and no MCP tool gets here.
library;

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/corrections.dart';
import 'package:book_guard_pc/src/day_pools.dart';
import 'package:book_guard_pc/src/grader.dart';
import 'package:book_guard_pc/src/ledger.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/session.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:book_guard_pc/src/write_lock.dart';
import 'package:python_compat/python_compat.dart';

/// Who judged a session that the owner accepted.
const manualGrader = 'manual';

const _topupPrefix = 'inclusive:';

// The credit of a paper session; a summary written again adds `#<attempt>`.
final _paperCredit = RegExp(r'^session:[0-9a-f]{16}-[0-9a-f]{16}(#\d+)?$');

/// Writes rows by hand.
extension ByHand on BookHome {
  /// Credits the session [id] as it stands, signed, and gives its row.
  ///
  /// [ignoreFloor] takes a session that was read too fast too, and the row
  /// says so. Throws [Refused].
  Future<Entry> accept(
    String id,
    String reason,
    DayPools pools, {
    bool ignoreFloor = false,
  }) async {
    final why = pythonStrip(reason);
    final row = await exclusive(dataFolder, () async {
      final view = (await snapshot(pools)).sessionOf(id);
      if (view == null) throw const Refused('No such session.');
      if (why.isEmpty) throw const Refused('A reason is required.');
      final tooFast = view.status == SessionState.tooFast;
      if (tooFast && !ignoreFloor) {
        throw const Refused(
          'This session is too fast to count (--ignore-floor waives it).',
        );
      }
      final verdict = Verdict(
        passed: true,
        feedback: 'accepted by hand: $why',
        ungraded: true,
        grader: manualGrader,
        floorWaived: tooFast,
      );
      return await recordVerdict(view.book, view.session, verdict, '', pools) ??
          (throw const Refused(alreadyCredited));
    });
    await publish(await snapshot(pools));
    return row;
  }

  /// Adds one page to each session credited before both of its ends counted,
  /// once each, and gives the rows. With [dryRun] nothing is written.
  Future<List<Entry>> backfillInclusive({bool dryRun = false}) =>
      exclusive(dataFolder, () async {
        final rows = ledger.load();
        final added = [
          for (final credit in rows.ofKind(Kind.credit))
            if (_paperCredit.hasMatch(credit.id) &&
                credit.detail['counting'] != 'inclusive' &&
                !rows.has('$_topupPrefix${credit.id}'))
              _topup(credit),
        ];
        if (!dryRun) added.forEach(ledger.append);
        return added;
      });
}

Entry _topup(Entry credit) => Entry(
  id: '$_topupPrefix${credit.id}',
  kind: Kind.credit,
  day: credit.day,
  amount: 1,
  detail: {
    'isbn': credit.detail['isbn'] ?? '',
    'title': credit.detail['title'] ?? '',
    'pages': '1',
    'ended_at': credit.detail['ended_at'] ?? '',
    'topup_of': credit.id,
    'feedback': 'The stop page counts too: one page added.',
  },
);
