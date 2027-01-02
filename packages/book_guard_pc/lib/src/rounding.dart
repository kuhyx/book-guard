/// Python's `round`: a half goes to the even neighbour.
library;

import 'package:python_compat/python_compat.dart';

/// [value] as a whole number.
int roundHalfEven(double value) => int.parse(pythonFixed(value, 0));

/// [value] with at most [places] digits after the point.
double roundTo(double value, int places) =>
    double.parse(pythonFixed(value, places));
