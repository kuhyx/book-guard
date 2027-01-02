/// No model gave an answer that can be used.
library;

/// The call failed. It never means "the answer is no".
class ModelUnavailable implements Exception {
  /// Creates it. [malformed] if there was an answer, but not as asked: then a
  /// second try is worth it.
  const new(this.message, {this.malformed = false});

  /// What went wrong.
  final String message;

  /// Whether it answered, but in no JSON.
  final bool malformed;

  @override
  String toString() => message;
}
