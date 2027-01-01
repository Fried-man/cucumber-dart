import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

// Fingerprint the reviewed contents, not just the names. Any edit to an
// uninstrumented library requires another review. Normalize checkout EOLs.
const _declarations = {
  'lib/cucumber.dart':
      '8366d891417dc07da3eaddd0fc8ef2960cd2b2daa87113d681fd3dc8dfa96b6e',
  'lib/hosting.dart':
      '2196aa4604258075e383f04d1d00dffc2909ccbbaa3b8eb32b77f8369debb23b',
  'lib/cucumber_core.dart':
      '5037058ce2a60694569091891392ea32acdcfc016fdb9d75f9989783741a9f41',
  'lib/engine.dart':
      '63f9362d4abe3c451135332d6f00b35307b521b85160ce222f6d1aebe5bb78ab',
  'lib/src/version.dart':
      '1d6d4cf151aded814dec7a6c22503af0acb6a143409f3e0e8f3b02ddcd9ea240',
  'lib/src/world/scenario.dart':
      '196f1dd8ee9a2eeca42f3e1a11abaf42075732b965fb25a2efb7bbefebe9cc2c',
  'lib/cucumber_flutter.dart':
      '5a5504fdf13c0a6379c6abf315da8987892e7934bcbfc06717bb8882dc3887ef',
};

/// Production sources relative to a package, including generated Dart.
Map<String, String> inventory() => {
  for (final dir in [Directory('lib'), Directory('bin')])
    if (dir.existsSync())
      for (final file in dir.listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          file.path.replaceAll(r'\', '/'): file.readAsStringSync().replaceAll(
            '\r\n',
            '\n',
          ),
};

String _digest(String text) => sha256.convert(utf8.encode(text)).toString();

/// Bind the exact report to the checkout, workflow attempt and producer.
String provenance(
  Map<String, String> sources,
  String report,
  String producer,
) => jsonEncode({
  'producer': producer,
  for (final key in ['GITHUB_SHA', 'GITHUB_RUN_ID', 'GITHUB_RUN_ATTEMPT'])
    key: Platform.environment[key],
  'sources': _digest(
    jsonEncode([
      for (final path in sources.keys.toList()..sort()) [path, sources[path]],
    ]),
  ),
  'report': _digest(report),
});

/// Union within a measurement: a location occurring only with zero stays zero.
class Counts {
  final _locations = <String, Set<int>>{};
  final _covered = <String, Set<int>>{};

  void _add(String path, Map<int, int> hits) {
    (_locations[path] ??= {}).addAll(hits.keys);
    (_covered[path] ??= {}).addAll(hits.keys.where((line) => hits[line]! > 0));
  }

  /// Dart VM reports use alternating location/count pairs for each script.
  void addVmHits(String path, List<Object?> pairs) {
    final hits = <int, int>{};
    if (pairs.length.isOdd) throw FormatException('Truncated hits: $path');
    for (var i = 0; i < pairs.length; i += 2) {
      final line = pairs[i] as int;
      final count = pairs[i + 1] as int;
      if (line < 1 || count < 0 || hits.containsKey(line)) {
        throw FormatException('Invalid VM hits: $path:$line');
      }
      hits[line] = count;
    }
    if (hits.isNotEmpty) _add(path, hits);
  }

  /// Catch loss of individual records, even when totals are self-consistent.
  void verify(Counts other, {bool compareHits = true}) {
    for (final path in {..._locations.keys, ...other._locations.keys}) {
      final expected = _locations[path] ?? {};
      final found = other._locations[path] ?? {};
      if (expected.length != found.length || !expected.containsAll(found)) {
        throw StateError(
          '$path: inconsistent locations: '
          '${expected.difference(found)} vs ${found.difference(expected)}',
        );
      }
      if (compareHits &&
          (_covered[path]!.length != other._covered[path]!.length ||
              !_covered[path]!.containsAll(other._covered[path]!))) {
        throw StateError('$path: VM and LCOV disagree on hits');
      }
    }
  }

  /// Every missed location keyed by its canonical package path.
  Set<String> get missed => {
    for (final path in _locations.keys)
      for (final line in _locations[path]!.difference(_covered[path]!))
        '$path:$line',
  };

  /// Print per-file results and reject any new miss.
  void check(String label, {Set<String> known = const {}}) {
    var total = 0;
    for (final path in _locations.keys.toList()..sort()) {
      final count = _locations[path]!.length;
      total += count;
      print('$path: ${_covered[path]!.length}/$count $label');
    }
    final gaps = missed;
    print('${total - gaps.length}/$total $label; missed: $gaps');
    final unexpected = gaps.difference(known);
    if (total == 0 || unexpected.isNotEmpty) {
      throw StateError('Uncovered $label: $unexpected');
    }
  }
}

final _data = RegExp(r'^(DA:|BRDA:)([1-9]\d*),(0,0,)?(\d+)$');

/// Read the strict subset emitted by coverage:format_coverage and Flutter.
/// Both currently key branch hits by line and write literal block/branch 0,0.
void readLcov(
  String name,
  String text,
  Map<String, String> sources,
  Counts lines,
  Counts branches, {
  String prefix = '',
}) {
  final seen = <String>{};
  var covered = 0;
  final fields = const LineSplitter().convert(text);
  var i = 0;
  while (i < fields.length) {
    final header = fields[i++].replaceAll(r'\', '/');
    final start = 'SF:$prefix';
    if (!header.startsWith(start)) {
      throw FormatException('$name: unexpected $header');
    }
    final path = header.substring(start.length);
    final source = sources[path];
    if (source == null || !seen.add(path)) {
      throw FormatException('$name: unknown or duplicate $path');
    }
    final length = const LineSplitter().convert(source).length;
    final da = <int, int>{};
    final br = <int, int>{};
    final totals = <String>[];
    while (i < fields.length && fields[i] != 'end_of_record') {
      final field = fields[i++];
      final match = _data.firstMatch(field);
      if (match == null) {
        totals.add(field);
        continue;
      }
      final line = int.parse(match[2]!);
      final branch = match[1] == 'BRDA:';
      final target = branch ? br : da;
      if (line > length ||
          target.containsKey(line) ||
          branch != (match[3] != null)) {
        throw FormatException('$name: invalid $field for $path');
      }
      target[line] = int.parse(match[4]!);
    }
    final hits = da.values.where((n) => n > 0).length;
    if (i == fields.length ||
        da.isEmpty ||
        br.isEmpty ||
        totals.join('\n') != 'LF:${da.length}\nLH:$hits') {
      throw FormatException(
        '$name: incomplete record or invalid fields for $path: $totals',
      );
    }
    i++;
    covered += hits;
    lines._add(path, da);
    branches._add(path, br);
  }
  if (covered == 0) throw StateError('$name: no line hits');
  for (final path in sources.keys.where((path) => !seen.contains(path))) {
    final hash = _digest(sources[path]!);
    if (_declarations[path] != hash) {
      throw StateError('$name: missing $path (SHA-256 $hash)');
    }
  }
}
