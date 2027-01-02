/// A time as Python keeps it: the instant, and the offset it was written with.
///
/// The files hold times of the phone and of this PC. A time that is read and
/// written again must come out with the same offset, or the two twins would
/// write other bytes.
library;

import 'package:book_guard/pace.dart';
import 'package:python_compat/python_compat.dart';

/// An instant with its offset.
class Moment implements Comparable<Moment> {
  /// The instant [at], shown [offset] from UTC.
  new(DateTime at, this.offset) : at = at.toUtc();

  /// [at] with the offset that this PC had then.
  factory local(DateTime at) => Moment(at, at.toLocal().timeZoneOffset);

  /// [at] in UTC.
  factory utc(DateTime at) => Moment(at, Duration.zero);

  /// As [tryParse], for a text that must be a time.
  factory parse(String text) =>
      tryParse(text) ?? (throw FormatException('not an ISO time', text));

  /// Python's `datetime.fromisoformat`; a time with no zone is local.
  /// Null if it is no time.
  static Moment? tryParse(String text) {
    final at = pythonInstantOf(text);
    if (at == null) return null;
    final zone = _zone.firstMatch(text);
    if (zone == null) return Moment.local(at);
    final sign = zone[2];
    if (sign == null) return Moment.utc(at);
    int part(int group) => int.parse(zone[group] ?? '0');
    final size = Duration(hours: part(3), minutes: part(4), seconds: part(5));
    return Moment(at, sign == '-' ? -size : size);
  }

  /// As [tryParse], but null for a time with no zone too.
  static Moment? tryParseZoned(String text) =>
      _zone.hasMatch(text) ? tryParse(text) : null;

  /// The instant, in UTC.
  final DateTime at;

  /// How far its clock is from UTC.
  final Duration offset;

  /// The day on the clock of this PC, as a day of the plan.
  DateTime get localDay {
    final here = at.toLocal();
    return utcDay(here.year, here.month, here.day);
  }

  /// Whole seconds since 1970.
  int get epochSeconds => at.microsecondsSinceEpoch ~/ 1000000;

  /// The time from [other] to this.
  Duration operator -(Moment other) => at.difference(other.at);

  /// Whether this is earlier.
  bool operator <(Moment other) => at.isBefore(other.at);

  /// Whether this is later.
  bool operator >(Moment other) => at.isAfter(other.at);

  /// Python's `isoformat(timespec='seconds')`.
  String get inSeconds => Moment(
    DateTime.fromMicrosecondsSinceEpoch(
      at.microsecondsSinceEpoch - at.microsecond - at.millisecond * 1000,
      isUtc: true,
    ),
    offset,
  ).toString();

  @override
  int compareTo(Moment other) => at.compareTo(other.at);

  /// Python's `isoformat()`.
  @override
  String toString() {
    final text = isoUtc(at.add(offset)).replaceFirst('+00:00', '');
    final size = offset.abs();
    String two(int value) => '$value'.padLeft(2, '0');
    final seconds = size.inSeconds % 60;
    return '$text${offset.isNegative ? '-' : '+'}${two(size.inHours)}'
        ':${two(size.inMinutes % 60)}${seconds == 0 ? '' : ':${two(seconds)}'}';
  }
}

final _zone = RegExp(
  r'[T ]\d\d.*?(?:([zZ])|([+-])(\d\d):?(\d\d)?:?(\d\d)?(?:\.\d+)?)$',
);

/// Python's `isoformat()` of [moment] in UTC.
String isoUtc(DateTime moment) {
  final at = moment.toUtc();
  final seconds = at.toIso8601String().substring(0, 19);
  final micros = at.millisecond * 1000 + at.microsecond;
  return micros == 0
      ? '$seconds+00:00'
      : '$seconds.${'$micros'.padLeft(6, '0')}+00:00';
}
