// Run from the package directory with `dart ../../tool/coverage.dart`.
import 'dart:convert';
import 'dart:io';

import 'package:coverage/coverage.dart';

import 'lcov.dart';

/// Fail before processing output from an unsuccessful producer.
Future<void> runChecked(String command, List<String> arguments) async {
  final process = await Process.start(
    command,
    arguments,
    mode: ProcessStartMode.inheritStdio,
    runInShell: command == 'flutter' && Platform.isWindows,
    environment: {'COLLECT_COVERAGE': '1'},
  );
  final code = await process.exitCode;
  if (code != 0) {
    throw ProcessException(command, arguments, 'Check failed', code);
  }
}

/// package:test collects package: libraries, but the CLI entry point has
/// a file: URI. Collect it in its own VM, as in gherkin/dart.
Future<void> _mergeCli() async {
  final process = await Process.start(Platform.resolvedExecutable, [
    '--disable-dart-dev',
    '--enable-vm-service=0',
    '--pause-isolates-on-exit',
    '--branch-coverage',
    'bin/merge.dart',
    '--help',
  ]);
  final errors = process.stderr.transform(utf8.decoder).join();
  final output = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .asBroadcastStream();
  final help = output.toList();
  try {
    final banner = await output
        .firstWhere(
          (line) => line.startsWith('The Dart VM service is listening on '),
        )
        .timeout(const Duration(minutes: 1));
    final data = await collect(
      Uri.parse(banner.split(' ').last),
      true,
      true,
      false,
      null,
      branchCoverage: true,
      timeout: const Duration(minutes: 1),
    );
    if (await process.exitCode != 0 ||
        !(await help).join('\n').contains('Usage: dart run cucumber:merge')) {
      throw StateError('merge --help failed: ${await errors}');
    }
    File('coverage/raw/cli.json').writeAsStringSync(jsonEncode(data));
  } finally {
    process.kill();
  }
}

Future<void> _dartTests(String package, Counts lines, Counts branches) async {
  final dart = Platform.resolvedExecutable;
  await runChecked(dart, [
    'test',
    '--test-randomize-ordering-seed=random',
    '--branch-coverage',
    '--coverage-package=^${package == 'cucumber' ? 'cucumber(_core)?' : package}\$',
    '--coverage=coverage/raw/unit',
  ]);
  if (package == 'cucumber') await _mergeCli();
  final expected = {
    for (final test in Directory(
      'test',
    ).listSync(recursive: true).whereType<File>())
      if (test.path.endsWith('_test.dart')) 'unit/${test.uri.path}.vm.json',
    if (package == 'cucumber') ...[
      'outcomes/test/before_all_test.dart.vm.json',
      'outcomes/test/cucumber_test.dart.vm.json',
      'cleanup/probes/cleanup_test.dart.vm.json',
      for (final probe in [
        'parse_only',
        'selection_allowed',
        'selection_native',
        'selection_tags',
      ])
        '$probe/probes/selection_test.dart.vm.json',
      'cli.json',
    ],
  };
  final raw = Directory('coverage/raw');
  final actual = {
    for (final file in raw.listSync(recursive: true).whereType<File>())
      file.uri.path.substring(raw.uri.path.length),
  };
  final missing = expected.difference(actual);
  final unexpected = actual.difference(expected);
  if (missing.isNotEmpty || unexpected.isNotEmpty) {
    throw StateError(
      'Raw coverage reports: missing $missing, unexpected $unexpected',
    );
  }
  final cli = File('bin/merge.dart').absolute.uri.toString();
  final prefix = 'package:$package/';
  for (final name in expected) {
    final raw = File('coverage/raw/$name');
    if (!raw.existsSync() || raw.lengthSync() == 0) {
      throw StateError('Missing coverage for $name');
    }
    final data = jsonDecode(raw.readAsStringSync());
    if (data case {
      'type': 'CodeCoverage',
      'coverage': final List<Object?> records,
    }) {
      final scope = name.endsWith('core_consumer_test.dart.vm.json')
          ? 'cucumber_core'
          : package;
      var measured = false;
      for (final record in records.cast<Map<String, Object?>>()) {
        final source = record['source'] as String;
        final hits = record['hits'] as List<Object?>;
        final branchHits = record['branchHits'] as List<Object?>;
        final target = name == 'cli.json'
            ? source == cli
            : source.startsWith('package:$scope/');
        if (target && hits.isNotEmpty && branchHits.isNotEmpty) measured = true;
        if (source != cli && !source.startsWith(prefix)) continue;
        final path = source == cli
            ? 'bin/merge.dart'
            : 'lib/${source.substring(prefix.length)}';
        lines.addVmHits(path, hits);
        branches.addVmHits(path, branchHits);
      }
      if (measured) continue;
    }
    throw FormatException('Missing production coverage in $name');
  }
  await runChecked(dart, [
    'run',
    'coverage:format_coverage',
    '--lcov',
    '--in=coverage/raw',
    '--report-on=lib,bin',
    '--base-directory=.',
    '--out=coverage/lcov.info',
  ]);
}

// Measured misses are reported and retained in the denominator. See docs/coverage.md.
const _coreGaps = {
  'lib/src/expressions/parameter_types.dart:121',
  'lib/src/expressions/tree_regexp.dart:196',
  'lib/src/glue/support_code_library.dart:490',
};

final _windowsLines = {
  'lib/src/merge_command.dart:301',
  for (final line in [481, 487, 488, 491]) 'lib/src/report_merging.dart:$line',
};

void _combined(Map<String, String> sources) {
  final lines = Counts();
  for (final id in [
    'linux-3.14.0',
    'macos-3.14.0',
    'windows-3.14.0',
    'linux-3.9.0',
  ]) {
    final base = 'coverage/$id/lcov';
    final text = File('$base.info').readAsStringSync();
    if (File('$base.json').readAsStringSync() !=
        provenance(sources, text, id)) {
      throw StateError('Stale or incompatible report: $id');
    }
    final branches = Counts();
    readLcov(id, text, sources, lines, branches);
    branches.check('$id branch lines');
  }
  lines.check('combined lines');
}

Future<void> main(List<String> args) async {
  final package = Directory.current.uri.pathSegments.reversed.skip(1).first;
  if (!['cucumber', 'cucumber_core', 'cucumber_flutter'].contains(package)) {
    throw StateError('Run from a package directory');
  }
  final sources = inventory();
  if (package == 'cucumber' &&
      args.length == 1 &&
      args.single == '--combined') {
    return _combined(sources);
  }
  final matrix =
      package == 'cucumber' && args.length == 1 && args.single == '--matrix';
  if (args.isNotEmpty && !matrix) throw ArgumentError.value(args);
  final raw = Directory('coverage/raw');
  if (raw.existsSync()) raw.deleteSync(recursive: true);
  final flutter = package == 'cucumber_flutter';
  final reports = {
    'lcov': '',
    if (flutter) ...{
      'timer': '../../',
      'outcomes': '../../',
      'reset': '../../',
    },
  };
  final metadata = File('coverage/lcov.json');
  if (metadata.existsSync()) metadata.deleteSync();
  for (final name in reports.keys) {
    final file = File('coverage/$name.info');
    if (file.existsSync()) file.deleteSync();
  }
  final rawLines = Counts();
  final rawBranches = Counts();
  if (flutter) {
    await runChecked('flutter', [
      'test',
      '--no-pub',
      '--branch-coverage',
      '--test-randomize-ordering-seed=random',
    ]);
  } else {
    await _dartTests(package, rawLines, rawBranches);
  }
  final lines = Counts();
  final branches = Counts();
  for (final MapEntry(key: name, value: prefix) in reports.entries) {
    final text = File('coverage/$name.info').readAsStringSync();
    if (name != 'lcov') {
      // Flutter fixtures use the same SDK, package sources and instrumentation.
      final fixtureLines = Counts();
      final fixtureBranches = Counts();
      readLcov(
        name,
        text,
        sources,
        fixtureLines,
        fixtureBranches,
        prefix: prefix,
      );
      lines.verify(fixtureLines, compareHits: false);
      branches.verify(fixtureBranches, compareHits: false);
    }
    readLcov(name, text, sources, lines, branches, prefix: prefix);
  }
  if (!flutter) {
    rawLines.verify(lines);
    rawBranches.verify(branches);
  }
  lines.check(
    '$package lines',
    known: matrix && !Platform.isWindows ? _windowsLines : {},
  );
  branches.check(
    '$package branch lines',
    known: package == 'cucumber_core' ? _coreGaps : {},
  );
  if (matrix) {
    final id =
        '${Platform.operatingSystem}-${Platform.version.split(' ').first}';
    metadata.writeAsStringSync(
      provenance(sources, File('coverage/lcov.info').readAsStringSync(), id),
    );
  }
}
