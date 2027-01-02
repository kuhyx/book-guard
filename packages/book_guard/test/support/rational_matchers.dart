import 'package:book_guard/pace.dart';
import 'package:test/test.dart';

/// Matches a [Rational] equal to `n / d` ([Rational] has no `==`).
Matcher eq(int n, [int d = 1]) => predicate<Rational>(
  (r) => r.compareTo(Rational.frac(n, d)) == 0,
  'equals $n/$d',
);
