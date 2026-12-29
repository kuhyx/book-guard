import 'package:book_guard_app/src/book_extras.dart';
import 'package:book_guard_app/src/book_info.dart';
import 'package:book_guard_app/src/index_job.dart';
import 'package:book_guard_app/src/pace/day_views.dart';
import 'package:book_guard_app/src/session_info.dart';

export 'package:book_guard_app/src/book_extras.dart';
export 'package:book_guard_app/src/book_info.dart';
export 'package:book_guard_app/src/index_job.dart';
export 'package:book_guard_app/src/session_info.dart';

/// `Reading/state.json`, as book-guard on the PC writes it (schema 1).
///
/// The PC is the only authority on pace and credit; offline, the app overlays
/// its own photos on the last snapshot (`local_session.dart`).
class GuardState {
  /// Creates a state.
  const new({
    required this.locked,
    required this.reason,
    required this.book,
    required this.pace,
    required this.todo,
    required this.sessions,
    required this.openStart,
    required this.generatedAt,
    this.openStartSha,
    this.openStartAt,
    this.photos = const [],
    this.claudeDownSince,
    this.claudeDownUntil,
    this.indexJob,
    this.paceInputs,
  });

  /// Parses the JSON document.
  factory fromJson(Map<String, dynamic> json) {
    final book = json['book'];
    final start = json['open_start'];
    final job = json['index_job'];
    return GuardState(
      locked: json['locked'] == true,
      reason: '${json['reason'] ?? ''}',
      book: book is Map<String, dynamic> ? BookInfo.fromJson(book) : null,
      pace: Pace.fromJson(json['pace'] as Map<String, dynamic>? ?? const {}),
      todo: [for (final t in json['todo'] as List? ?? const []) '$t'],
      sessions: [
        for (final s in json['sessions'] as List? ?? const [])
          if (s is Map<String, dynamic>) SessionInfo.fromJson(s),
      ],
      openStart: start is Map<String, dynamic> ? _int(start['page']) : null,
      openStartSha: start is Map<String, dynamic> && start['sha'] is String
          ? start['sha'] as String
          : null,
      openStartAt: start is Map<String, dynamic>
          ? DateTime.tryParse('${start['taken_at']}')
          : null,
      generatedAt: DateTime.tryParse('${json['generated_at']}'),
      claudeDownSince: DateTime.tryParse('${json['claude_down_since']}'),
      claudeDownUntil: DateTime.tryParse('${json['claude_down_until']}'),
      paceInputs: PaceInputs.fromJson(json['pace_inputs']),
      photos: [
        for (final p in json['photos'] as List? ?? const [])
          if (p is Map<String, dynamic>) PhotoInfo.fromJson(p),
      ],
      indexJob: job is Map<String, dynamic> ? IndexJob.fromJson(job) : null,
    );
  }

  /// Whether the PC is locked right now.
  final bool locked;

  /// Why (or why not).
  final String reason;

  /// The book being read, if registered.
  final BookInfo? book;

  /// This month's pace position.
  final Pace pace;

  /// What to do next, most urgent first.
  final List<String> todo;

  /// Recent sessions, oldest first.
  final List<SessionInfo> sessions;

  /// The page of a start photo still waiting for its end photo.
  final int? openStart;

  /// The PC's key for that start (a photo's sha256, or a manual start's):
  /// a stop taken offline pairs with it (`checkPageFor`).
  final String? openStartSha;

  /// When that start was taken (or set from the PC's CLI).
  final DateTime? openStartAt;

  /// When the PC wrote this snapshot.
  final DateTime? generatedAt;

  /// The newest uploaded photos, newest first.
  final List<PhotoInfo> photos;

  /// Since when the PC's Claude calls (the summary grader) fail, if they do.
  final DateTime? claudeDownSince;

  /// When that outage ends by the CLI's own word ("resets 4:40pm"), if known.
  final DateTime? claudeDownUntil;

  /// The last dropped book file's indexing, if any.
  final IndexJob? indexJob;

  /// What the week/month/any-day/simulation views are computed from,
  /// offline; null from a PC that predates them (the views hide).
  final PaceInputs? paceInputs;

  /// Sessions waiting for a summary. An older PC's `needs-check-photo`
  /// counts too: no check page is asked for since 2026-11-27. Read in the
  /// app, a session never asks: the PC credits it by its reading data.
  List<SessionInfo> get needSummary => sessions
      .where(
        (s) =>
            !s.estimated &&
            (s.status == 'needs-quiz' || s.status == 'needs-check-photo'),
      )
      .toList();
}

int? _int(Object? raw) => raw is int ? raw : int.tryParse('${raw ?? ''}');

/// The month's pace position.
class Pace {
  /// Creates a pace.
  const new({
    required this.month,
    required this.target,
    required this.pages,
    required this.required,
    required this.behind,
    required this.carriedDebt,
    this.todayRequired,
    this.todayQuota,
    this.pagesToday = 0,
    this.bonusToday = false,
    this.excused = 0,
    this.daily = false,
  });

  /// Parses the `pace` object.
  factory fromJson(Map<String, dynamic> json) => Pace(
    month: '${json['month'] ?? ''}',
    target: _int(json['target']) ?? 0,
    pages: _int(json['pages']) ?? 0,
    required: _int(json['required']) ?? 0,
    behind: _int(json['behind']) ?? 0,
    carriedDebt: _int(json['carried_debt']) ?? 0,
    todayRequired: _int(json['today_required']),
    todayQuota: _int(json['today_quota']),
    pagesToday: _int(json['pages_today']) ?? 0,
    bonusToday: json['bonus_today'] == true,
    excused: _int(json['excused']) ?? 0,
    daily: json['daily'] == true,
  );

  /// `YYYY-MM`.
  final String month;

  /// Pages due this month (the month's goal + its share of the year balance).
  final int target;

  /// Pages credited this month.
  final int pages;

  /// Where the pace line is today.
  final int required;

  /// Pages short of the line.
  final int behind;

  /// This month's share of pages owed from earlier months.
  final int carriedDebt;

  /// Today's requirement: the day's credited pages reaching it earn the +1h.
  /// Null from a PC that predates it: then no bonus is promised.
  final int? todayRequired;

  /// What today asks: [todayRequired] except on a sick day, which asks 0
  /// while its [todayRequired] still earns the +1h. Null from an older PC.
  final int? todayQuota;

  /// Pages credited today, by the day the reading ended.
  final int pagesToday;

  /// A credit today already carries the bonus.
  final bool bonusToday;

  /// Pages the month's sick days were excused (off the target): only before
  /// the resplit, 0 from it on.
  final int excused;

  /// One number a day (the PC's resplit rule): [todayRequired] alone opens
  /// the lock and earns the hour, and [required] is the line tonight.
  final bool daily;

  /// Whether [pages] more credited today would earn the day's +1h.
  bool earnsBonus(int pages) => switch (todayRequired) {
    final required? =>
      !bonusToday && pages > 0 && pagesToday + pages >= required,
    null => false,
  };
}
