// Run from the package directory with `dart ../../tool/coverage.dart`.
import 'dart:convert';
import 'dart:io';

import 'package:coverage/coverage.dart';

Future<void> _run(String command, List<String> arguments) async {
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

Future<void> _dartTests(String package) async {
  final dart = Platform.resolvedExecutable;
  await _run(dart, [
    'test',
    '--test-randomize-ordering-seed=random',
    '--branch-coverage',
    '--coverage-package=^$package\$',
    '--coverage=coverage/raw/unit',
  ]);
  if (package == 'cucumber') await _mergeCli();
  for (final name in [
    for (final test in Directory(
      'test',
    ).listSync(recursive: true).whereType<File>())
      if (test.path.endsWith('_test.dart')) 'unit/${test.path}.vm.json',
    if (package == 'cucumber') ...[
      'outcomes/test/before_all_test.dart.vm.json',
      'outcomes/test/cucumber_test.dart.vm.json',
      'cleanup/probes/cleanup_test.dart.vm.json',
      'cli.json',
    ],
  ]) {
    final raw = File('coverage/raw/$name');
    if (!raw.existsSync() || raw.lengthSync() == 0) {
      throw StateError('Missing coverage for $name');
    }
  }
  await _run(dart, [
    'run',
    'coverage:format_coverage',
    '--lcov',
    '--in=coverage/raw',
    '--report-on=lib,bin',
    '--base-directory=.',
    '--out=coverage/lcov.info',
  ]);
}

// The VM emits no line records for export libraries, constants or abstract
// declarations. Still inspect these paths on every run and count any records
// they acquire. New files must appear in coverage.
const _declarations = {
  'cucumber_core': {
    'lib/cucumber_core.dart',
    'lib/engine.dart',
    'lib/src/version.dart',
    'lib/src/world/scenario.dart',
  },
  'cucumber': {'lib/cucumber.dart', 'lib/hosting.dart'},
  'cucumber_flutter': {'lib/cucumber_flutter.dart'},
};

/// Flutter emits LCOV directly, relative to each fixture. Preserve the union
/// of executable lines, including zeros unique to one process.
void _check(
  String package,
  Map<String, String> reports, {
  bool requireFull = true,
}) {
  final root = Directory.current.absolute.uri;
  final sources = {
    for (final dir in [Directory('lib'), Directory('bin')])
      if (dir.existsSync())
        for (final file in dir.listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart')) file.absolute.uri: file,
  };
  final lines = <File, Map<int, int>>{};
  for (final MapEntry(key: name, value: base) in reports.entries) {
    final seen = <File>{};
    final report = File('coverage/$name.info').readAsStringSync().trim();
    if (!report.endsWith('end_of_record')) {
      throw FormatException('Incomplete $name report');
    }
    var hits = 0;
    for (final record in report.split('end_of_record')) {
      if (record.trim().isEmpty) continue;
      final fields = const LineSplitter().convert(record.trim());
      final uri = root
          .resolve(base)
          .resolveUri(
            Uri.file(fields.first.substring(3).replaceAll(r'\', '/')),
          );
      final file = sources[uri];
      if (!fields.first.startsWith('SF:') || file == null) {
        throw FormatException('Unexpected source $uri in $name');
      }
      if (!seen.add(file)) {
        throw FormatException('Duplicate source $uri in $name');
      }
      final counts = lines.putIfAbsent(file, () => {});
      final records = <int>{};
      final length = file.readAsLinesSync().length;
      var covered = 0;
      for (final field in fields.where((s) => s.startsWith('DA:'))) {
        final [line, count] = field
            .substring(3)
            .split(',')
            .map(int.parse)
            .toList();
        if (line < 1 || line > length || count < 0 || !records.add(line)) {
          throw FormatException('Invalid $field for $uri in $name');
        }
        counts[line] = (counts[line] ?? 0) + count;
        if (count > 0) covered++;
      }
      if (records.isEmpty ||
          !fields.contains('LF:${records.length}') ||
          !fields.contains('LH:$covered')) {
        throw FormatException('Invalid line totals for $uri in $name');
      }
      hits += covered;
    }
    if (hits == 0) throw StateError('No coverage in $name');
    for (final file in sources.values) {
      if (!seen.contains(file) &&
          !_declarations[package]!.contains(file.path.replaceAll(r'\', '/'))) {
        throw StateError('Missing ${file.path} in $name');
      }
    }
  }
  var missed = 0;
  var total = 0;
  for (final file in sources.values) {
    final path = file.path.replaceAll(r'\', '/');
    final counts = lines[file];
    if (counts == null || counts.isEmpty) {
      print('$path: declarations only');
      continue;
    }
    final gaps = counts.keys.where((line) => counts[line] == 0).toList()
      ..sort();
    total += counts.length;
    missed += gaps.length;
    print(
      '$path: ${counts.length - gaps.length}/${counts.length}${gaps.isEmpty ? '' : ' missed $gaps'}',
    );
  }
  print('$package: ${total - missed}/$total lines');
  if (total == 0 || requireFull && missed > 0) {
    throw StateError('100% line coverage required');
  }
}

Future<void> main(List<String> args) async {
  final package = Directory.current.uri.pathSegments.reversed.skip(1).first;
  if (!_declarations.containsKey(package)) {
    throw StateError('Run from a package directory');
  }
  if (package == 'cucumber' && args.join() == '--combined') {
    _check(package, {
      for (final os in ['ubuntu', 'macos', 'windows'])
        '$os-latest-3.14.0/lcov': './',
      'ubuntu-latest-3.9.0/lcov': './',
    });
    return;
  }
  final matrix = package == 'cucumber' && args.join() == '--matrix';
  if (args.isNotEmpty && !matrix) throw ArgumentError.value(args);
  final raw = Directory('coverage/raw');
  if (raw.existsSync()) raw.deleteSync(recursive: true);
  final flutter = package == 'cucumber_flutter';
  final reports = {
    'lcov': './',
    if (flutter) ...{'timer': 'fixtures/e2e/', 'outcomes': 'fixtures/e2e/'},
  };
  for (final name in reports.keys) {
    final file = File('coverage/$name.info');
    if (file.existsSync()) file.deleteSync();
  }
  if (flutter) {
    await _run('flutter', [
      'test',
      '--no-pub',
      '--branch-coverage',
      '--test-randomize-ordering-seed=random',
    ]);
  } else {
    await _dartTests(package);
  }
  _check(package, reports, requireFull: !matrix);
}
