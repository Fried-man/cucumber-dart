// Runs Cucumber Compatibility Kit samples through the real dart test host
// (fixtures/cck) and compares the NDJSON it writes with the expected messages,
// using the harness of packages/cucumber_core/test/compatibility (design §10).
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../cucumber_core/test/compatibility/cck.dart';
import 'support/compatibility_skips.dart';
import 'support/dart_test_runner.dart';

final String _fixture = fixtureDirectory('cck');

void main() {
  final skipped = {...skippedSamples, ...skippedThroughDartTest};
  final samples = [
    for (final sample in kit.samples)
      if (!skipped.containsKey(sample.name)) sample,
  ];
  late DartTestRun run;

  setUpAll(() async {
    final target = Directory(p.join(_fixture, 'samples'));
    if (target.existsSync()) target.deleteSync(recursive: true);
    for (final sample in samples) {
      final copy = Directory(p.join(target.path, sample.name))
        ..createSync(recursive: true);
      for (final file in sample.directory.listSync().whereType<File>()) {
        final path = p.join(copy.path, p.basename(file.path));
        if (file.path.endsWith('.feature')) {
          File(
            path,
          ).writeAsStringSync(file.readAsStringSync().replaceAll('\r\n', '\n'));
        } else if (!file.path.endsWith('.ts')) {
          file.copySync(path);
        }
      }
    }
    final build = Directory(p.join(_fixture, 'build'));
    if (build.existsSync()) build.deleteSync(recursive: true);

    run = await runDartTest(
      _fixture,
      environment: {'CCK_SAMPLES': samples.map((s) => s.name).join(',')},
    );
  });

  test('the samples ran', () {
    expect(run.featureTests, isNotEmpty, reason: run.describe());
  });

  // Skipped samples are reported as skipped tests, as in cucumber_core.
  for (final sample in kit.samples) {
    final name = sample.name;
    test(name, skip: skipped[name], () async {
      final file = File(p.join(_fixture, 'build', 'cck', '$name.ndjson'));
      expect(file.existsSync(), isTrue, reason: run.describe());
      final actual = readNdjson(file.path);
      final problems = [
        ...compareMessages(await expectedMessages(sample), actual),
        ...partialOrderProblems(actual),
      ];
      if (problems.isNotEmpty) {
        fail('${problems.length} problem(s):\n\n${problems.join('\n\n')}');
      }

      // package:test saw the same outcomes as the messages report.
      final tests = [
        for (final t in run.featureTests)
          if (t.name.startsWith('$name ')) t.outcome,
      ];
      expect(tests, hasLength(ofType(actual, 'pickle').length));
      expect(tests..sort(), _expectedOutcomes(actual)..sort());
    });
  }
}

/// The `package:test` outcome of each pickle, from the final attempts in
/// [envelopes]: PASSED passes, SKIPPED is skipped, the rest fail (as do
/// pickles that never ran because a `BeforeAll` hook failed).
List<String> _expectedOutcomes(List<Map<String, Object?>> envelopes) {
  final testCaseOfStarted = {
    for (final s in ofType(envelopes, 'testCaseStarted'))
      s['id']! as String: s['testCaseId']! as String,
  };
  final statuses = <String, List<String>>{};
  for (final f in ofType(envelopes, 'testStepFinished')) {
    final result = f['testStepResult']! as Map<String, Object?>;
    (statuses[f['testCaseStartedId']! as String] ??= []).add(
      result['status']! as String,
    );
  }
  const severity = [
    'UNKNOWN',
    'PASSED',
    'SKIPPED',
    'PENDING',
    'UNDEFINED',
    'AMBIGUOUS',
    'FAILED',
  ];
  final outcomes = <String>[];
  for (final f in ofType(envelopes, 'testCaseFinished')) {
    if (f['willBeRetried'] == true) continue;
    final started = f['testCaseStartedId']! as String;
    assert(testCaseOfStarted.containsKey(started));
    final worst = (statuses[started] ?? const ['PASSED']).fold(
      'PASSED',
      (a, b) => severity.indexOf(b) > severity.indexOf(a) ? b : a,
    );
    outcomes.add(switch (worst) {
      'PASSED' => 'passed',
      'SKIPPED' => 'skipped',
      _ => 'failed',
    });
  }
  final notRun = ofType(envelopes, 'pickle').length - outcomes.length;
  return [...outcomes, for (var i = 0; i < notRun; i++) 'failed'];
}
