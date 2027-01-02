/// The commands that only the owner may give; each leaves a signed row.
library;

import 'package:book_guard_pc/src/by_hand.dart';
import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/day_verbs.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/corrections.dart';
import 'package:python_compat/arguments.dart';

const ({Kind kind, String name, bool optional}) _session = (
  name: 'session',
  kind: Kind.text,
  optional: false,
);

/// Them.
extension HandVerbs on Program {
  /// By name.
  Map<String, Verb> get handVerbs => {
    'backfill-inclusive': (
      use: 'add the stop page to old sessions',
      takes: const Arguments(options: {'--dry-run': Option.flag()}),
      run: _backfill,
    ),
    'retime': (
      use: 'widen a session the app lost a photo of',
      takes: const Arguments(
        options: {
          '--start': Option(required: true),
          '--end': Option(),
          '--reason': Option(required: true),
        },
        places: [_session],
      ),
      run: (values) => _signed('retime', () async {
        final end = values['--end'];
        final line = await home.widen(
          '${values['session']}',
          momentOf('--start', values['--start']!),
          end == null ? null : momentOf('--end', end),
          '${values['--reason']}',
          pools,
        );
        return 'retimed $line';
      }),
    ),
    'accept': (
      use: 'credit a session by hand, without the grader',
      takes: const Arguments(
        options: {
          '--reason': Option(required: true),
          '--ignore-floor': Option.flag(),
        },
        places: [_session],
      ),
      run: (values) => _signed('accept', () async {
        final row = await home.accept(
          '${values['session']}',
          '${values['--reason']}',
          pools,
          ignoreFloor: values.containsKey('--ignore-floor'),
        );
        final waived = row.detail['floor'] == 'waived';
        return 'accepted p. ${row.detail['start_page']}-'
            '${row.detail['end_page']}: ${row.amount} pages'
            '${waived ? ' (speed floor waived)' : ''}';
      }),
    ),
    'start': (
      use: 'open a session without a start photo',
      takes: const Arguments(
        options: {
          '--page': Option(kind: Kind.integer, required: true),
          '--at': Option(required: true),
          '--isbn': Option(),
          '--reason': Option(required: true),
        },
      ),
      run: (values) => _signed('start', () async {
        final line = await home.startByHand(
          page: values['--page']! as int,
          at: momentOf('--at', values['--at']!),
          reason: '${values['--reason']}',
          pools: pools,
          isbn: values['--isbn'] as String?,
        );
        return 'started $line';
      }),
    ),
  };

  Future<int> _signed(String name, Future<String> Function() work) async {
    try {
      emit(await work());
      return 0;
    } on Refused catch (error) {
      home.warn('$name refused: $error');
      complain('$error');
      return 1;
    }
  }

  Future<int> _backfill(Map<String, Object> values) async {
    final dry = values.containsKey('--dry-run');
    final added = await home.backfillInclusive(dryRun: dry);
    if (added.isEmpty) {
      emit('nothing to add');
      return 0;
    }
    final days = <String, int>{};
    for (final row in added) {
      days.update(row.day, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final day in days.keys.toList()..sort()) {
      emit('${dry ? 'would add' : 'added'} $day +${days[day]}');
    }
    emit('total +${added.length} pages in ${added.length} sessions');
    return 0;
  }
}
