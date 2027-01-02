import 'dart:io';

import 'package:cucumber/cucumber.dart';
import 'package:cucumber/hosting.dart';
import 'package:cucumber/src/suite.dart' show findPackageRoot;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class HostWorld extends World {
  HostWorld() {
    created++;
  }

  static int created = 0;
}

void main() {
  test('outside any package the starting directory is the discovery root', () {
    final temp = Directory.systemTemp.createTempSync('no_package_');
    addTearDown(() => temp.deleteSync(recursive: true));
    expect(findPackageRoot(p.join(temp.path, '.')), temp.absolute.path);
  });
  test('suite declaration diagnoses missing glue', () {
    expect(
      CucumberSuite<HostWorld>(CucumberOptions()).declare,
      throwsA(
        isA<CucumberConfigurationException>().having(
          (e) => '$e',
          'diagnostic',
          startsWith('CucumberConfigurationException: No glue'),
        ),
      ),
    );
  });

  group('inferred host World', () {
    final collected = CollectingPlugin();
    tearDownAll(() {
      // Native filtering can exclude the scenario.
      if (!collected.isClosed) return;
      expect(
        collected.envelopes.map((e) => e.testStepFinished).nonNulls,
        hasLength(2),
      );
    });
    final base = CucumberOptions(
      observers: [
        CallbackPlugin((e) {
          e.pickle?.steps.clear();
        }),
        collected,
      ],
      features: ['test/support/hosting.feature'],
      glue: [
        Given('a step', (_InferredWorld w) => w.started = true),
        When('another step', (_InferredWorld w) => expect(w.started, isTrue)),
      ],
    );
    final options = base.withWorld(_InferredWorld.new);
    test('factory determines the World type', () {
      expect(options, isA<CucumberOptions<_InferredWorld>>());
    });
    declareCucumberSuite(
      options,
      retryGuard: () => throw StateError('no retries'),
    );
  });

  test('declaration distinguishes failed discovery from empty selection', () {
    for (final (feature, strict, reason) in [
      ('test/support/missing_*.feature', null, 'No feature files found'),
      ('test/support/hosting.feature', true, 'No scenarios selected'),
    ]) {
      expect(
        () => cucumber(
          features: [feature],
          glue: [],
          tags: '@missing',
          failOnEmpty: strict,
        ),
        throwsA(
          isA<CucumberConfigurationException>().having(
            (e) => e.message,
            'reason',
            startsWith(reason),
          ),
        ),
      );
    }
  });

  final declared = <(String, TestLocation, List<String>?, Timeout?)>[];
  final steps = <String>[];
  var checks = 0;
  var registered = false;

  group('declareCucumberSuite', () {
    declareCucumberSuite<HostWorld>(
      CucumberOptions(
        features: ['test/support/hosting.feature'],
        glue: [
          Given('a step', (HostWorld w) => steps.add('a step')),
          When('another step', (HostWorld w) => steps.add('another step')),
        ],
        retry: 1,
        suiteName: 'hosting_test',
      ),
      defaultWorld: HostWorld.new,
      retryGuard: () => Before(() => steps.add('guard')),
      registerHostFailures: (report) => registered = true,
      declareScenario: (name, body, {required location, tags, timeout}) {
        declared.add((name, location, tags, timeout));
        test(name, body, location: location, tags: tags, timeout: timeout);
      },
      afterUserCode: () => checks++,
    );

    // Check only the group that actually ran the registered scenario.
    tearDownAll(() {
      expect(declared, hasLength(1));
      expect(
        registered,
        isTrue,
        reason: 'host failures can be forwarded to the plan',
      );
      final (name, location, tags, timeout) = declared.single;
      expect(name, 'declared by the host');
      expect(
        p.fromUri(location.uri),
        p.join(p.current, 'test', 'support', 'hosting.feature'),
      );
      expect(location.line, 3);
      expect(tags, isNull);
      // retry: 1 doubles the timeout, as for package:test tests.
      expect(timeout, const Timeout.factor(2));
      expect(steps, ['guard', 'a step', 'another step']);
      expect(HostWorld.created, 1);
      expect(
        checks,
        3,
        reason: 'afterUserCode runs after the guard and each step',
      );
    });
  });
}

class _InferredWorld {
  bool started = false;
}
