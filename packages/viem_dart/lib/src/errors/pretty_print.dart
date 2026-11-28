/// viem's `prettyPrint`: the `key: value` lines of the entries that have a
/// value, keys padded to the longest.
String prettyPrint(Map<String, Object?> entries) {
  final present = entries.entries.where((e) => e.value != null).toList();
  final width = present.fold<int>(
    0,
    (max, e) => e.key.length > max ? e.key.length : max,
  );
  return present
      .map((e) => '  ${'${e.key}:'.padRight(width + 1)}  ${e.value}')
      .join('\n');
}
