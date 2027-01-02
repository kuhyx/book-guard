/// Python's `sorted`: things that compare as equal keep their order.
library;

/// [items] in the order of [compare].
List<T> stableSorted<T>(Iterable<T> items, int Function(T, T) compare) {
  final all = items.indexed.toList()
    ..sort((one, other) {
      final order = compare(one.$2, other.$2);
      return order != 0 ? order : one.$1.compareTo(other.$1);
    });
  return [for (final (_, item) in all) item];
}
