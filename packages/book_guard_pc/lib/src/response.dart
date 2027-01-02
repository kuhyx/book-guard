/// What the app reads back after a request.
library;

/// The words that a reply can hold. The app shows each as a sign of its own;
/// the sentences go to the log of this PC only.
const replyCodes = {
  // Done.
  'registered', 'switched', 'found', 'saved', 'requeued', 'read', //
  'times_set', 'note_saved', 'note_updated', 'note_kept', 'recorded',
  'already_recorded', 'passed', 'failed', 'ungraded', 'already_credited',
  // Refused.
  'bad_isbn', 'bad_time', 'bad_pages', 'bad_note', 'bad_file', 'offline',
  'unknown_isbn', 'unknown_book', 'no_book', 'not_waiting', 'no_box',
  'no_photo', 'bad_page', 'already_read', 'photo_gone', 'no_page',
  'no_session', 'already_graded', 'outside_photos', 'too_short', 'overlap',
  'paper_overlap', 'refused', 'unknown_type', 'error',
};

/// A word of [replyCodes], and numbers.
class Response {
  /// The request was done.
  new ok(this.code, {this.passed, this.data}) : ok = true {
    _check();
  }

  /// It was refused.
  new no(this.code, {this.passed, this.data}) : ok = false {
    _check();
  }

  /// Whether it was done.
  final bool ok;

  /// One of [replyCodes].
  final String code;

  /// The verdict on a summary.
  final bool? passed;

  /// What belongs to the code.
  final Map<String, Object?>? data;

  /// The reply to the request [id], as it goes into its file.
  Map<String, Object?> toRow(String id) => {
    'id': id,
    'ok': ok,
    'code': code,
    'passed': ?passed,
    'data': ?data,
  };

  void _check() {
    if (!replyCodes.contains(code)) {
      throw ArgumentError.value(code, 'code', 'unknown reply code');
    }
  }
}
