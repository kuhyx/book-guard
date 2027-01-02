/// What all monitors share: the state of the reading, what is typed, and what
/// the last action did.
library;

import 'dart:async';

import 'package:book_guard_gate/src/lock_jobs.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:flutter/widgets.dart';

/// Between two looks for new photos.
const Duration kPhotoPause = Duration(seconds: 30);

/// What the last action did: a sign, and maybe a text to read.
typedef Feedback = ({Picto icon, String detail});

/// The state of the lock.
class GateState extends ChangeNotifier {
  /// Shows [snap]; [close] ends the lock.
  new(this.check, this.jobs, this._snap, {required this.close});

  /// The rules.
  final LockCheck check;

  /// The slow work.
  final LockJobs jobs;

  /// Ends the lock.
  final VoidCallback close;

  /// The summary that is typed.
  final summary = TextEditingController();

  /// The sentence of the escape that is typed.
  final escape = TextEditingController();

  /// The reading.
  Snapshot get snap => _snap;
  Snapshot _snap;

  /// What the last action did; null before the first one.
  Feedback? get feedback => _feedback;
  Feedback? _feedback;

  /// Whether a summary is being graded.
  bool get isGrading => _isGrading;
  bool _isGrading = false;

  bool _isBusy = false;
  bool _isOver = false;

  /// Whether the sign on top is a closed lock; in the evening it always is.
  bool get isLocked => check.isEvening || snap.verdict.locked;

  /// What the lock counts. In the evening it is the bonus of today first.
  List<Gauge> get gauges => check.isEvening
      ? [
          (
            icon: Picto.moon,
            value: snap.pace.pagesToday,
            total: snap.pace.bonusAt,
            mark: null,
            done: false,
          ),
          snap.gauges.first,
        ]
      : snap.gauges;

  /// Reads the new photos, unless other work goes on.
  Future<void> readPhotos() => _work(jobs.readPhotos);

  /// Sends the summary for the oldest session that waits for one.
  Future<void> submit() async {
    final waiting = snap.awaitingQuiz.firstOrNull;
    final text = summary.text.trim();
    if (waiting == null || text.isEmpty) return;
    // Not taken: he sends it again in a moment.
    if (_isBusy) return _say(Picto.retry);
    _isGrading = true;
    notifyListeners();
    await _work(() async {
      final (:passed, :missing) = await jobs.grade(waiting.session.id, text);
      summary.clear();
      _say(
        passed ? Picto.ok : Picto.no,
        passed ? '' : missing.map((topic) => '- $topic').join('\n'),
      );
    });
  }

  /// Spends an escape, if the sentence is right.
  Future<void> spendEscape() async {
    try {
      final refused = await check.home.escapeToday(snap, escape.text);
      if (refused == null) return await refresh();
      _say(Picto.no, refused == 'wrong_phrase' ? escapePhrase : '');
    } on Object catch (error, stack) {
      _failed('escape', error, stack);
    }
  }

  /// Looks at the reading again, and lets go when it is enough.
  Future<void> refresh() async {
    try {
      final (:snap, :isOpen) = await check.look();
      if (_isOver) return;
      _snap = snap;
      if (isOpen) {
        check.home.warn('released: ${snap.verdict.reason}');
        return close();
      }
      notifyListeners();
    } on Object catch (error, stack) {
      _failed('look', error, stack);
    }
  }

  Future<void> _work(Future<void> Function() job) async {
    if (_isBusy || _isOver) return;
    _isBusy = true;
    try {
      await job();
    } on Object catch (error, stack) {
      _failed('work', error, stack);
    } finally {
      _isBusy = false;
      _isGrading = false;
    }
    await refresh();
  }

  // The lock stays: a failure must not open it.
  void _failed(String what, Object error, StackTrace stack) {
    check.home.warn('$what failed inside the lock: $error\n$stack');
    _say(Picto.warn);
  }

  void _say(Picto icon, [String detail = '']) {
    if (_isOver) return;
    _feedback = (icon: icon, detail: detail);
    notifyListeners();
  }

  /// Nothing is shown or started from now on.
  void stop() => _isOver = true;
}
