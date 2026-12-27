/// Validates and copies a JSON-compatible World parameter tree.
///
/// [readOnly] freezes the entire snapshot for use in host configuration.
/// Mutable application resources belong in the World factory.
Map<String, Object?> copyWorldParameters(
  Map<String, Object?> input, {
  bool readOnly = false,
}) {
  final ancestors = Set<Object>.identity();

  Object? copy(Object? value, String path) {
    if (value == null ||
        value is String ||
        value is bool ||
        value is num && value.isFinite) {
      return value;
    }
    if (!ancestors.add(value)) throw ArgumentError('Cycle at $path.');
    try {
      if (value is Map<Object?, Object?>) {
        final result = <String, Object?>{};
        for (final entry in value.entries) {
          final key = entry.key;
          if (key is! String) {
            throw ArgumentError('Expected a string key at $path.');
          }
          result[key] = copy(entry.value, '$path.$key');
        }
        return readOnly ? Map<String, Object?>.unmodifiable(result) : result;
      }
      if (value is List<Object?>) {
        final result = [
          for (final (i, item) in value.indexed) copy(item, '$path[$i]'),
        ];
        return readOnly ? List<Object?>.unmodifiable(result) : result;
      }
      throw ArgumentError(
        'Expected a JSON value at $path, got ${value.runtimeType}.',
      );
    } finally {
      ancestors.remove(value);
    }
  }

  return copy(input, 'worldParameters')! as Map<String, Object?>;
}
