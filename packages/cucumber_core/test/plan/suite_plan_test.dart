import 'dart:async';

import 'package:cucumber_core/engine.dart';
import 'package:cucumber_core/src/plan/plan_nodes.dart'
    show buildPickleNode, buildPlanTree;
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:test/test.dart';

import '../support.dart';

const _feature = '''
@feature
Feature: Shopping

  Scenario: Browse
    Given a step

  Rule: Payments
    @card
    Scenario Outline: Pay with <method>
      Given a step

      Examples: Cards
        | method |
        | visa   |
        | amex   |

      @cash
      Examples:
        | method |
        | cash   |

    Scenario: Refund
      Given a step
''';

final _glue = [Given('a step', () {})];

SuitePlan _plan({
  RunOptions options = const RunOptions(),
  List<Plugin> plugins = const [],
}) => SuitePlan.create(
  features: [const FeatureSource(uri: 'features/shop.feature', data: _feature)],
  glue: _glue,
  options: options,
  plugins: plugins,
);

String _describe(PlanNode node, [String indent = '']) {
  final line =
      '$indent${node.runtimeType}: ${node.displayName} '
      '(${node.location.line})';
  if (node is PlanGroup) {
    return [
      line,
      for (final c in node.children) _describe(c, '$indent  '),
    ].join('\n');
  }
  return line;
}

final class _BrokenTimer extends CucumberPlatform {
  final error = UnsupportedError('No monotonic clock');

  @override
  Stopwatch startStopwatch() => throw error;
}

void main() {
  test(
    'source identity is unique within a batch, independent of ID scheme',
    () {
      const first = FeatureSource(uri: 'a.feature', data: _feature);
      for (final ids in [IdScheme.incrementing(), IdScheme.deterministic()]) {
        final loader = SourceLoader(ids);
        for (final second in [
          first,
          const FeatureSource(uri: 'a.feature', data: 'Feature: another'),
        ]) {
          final sources = [first, second];
          final error = throwsA(
            isA<ArgumentError>().having(
              (e) => e.invalidValue,
              'duplicate URI',
              'a.feature',
            ),
          );
          expect(() => loader.loadAll(sources), error);
          final observer = CollectingPlugin();
          expect(
            () => SuitePlan.create(
              features: sources,
              glue: _glue,
              ids: ids,
              plugins: [observer],
            ),
            error,
          );
          expect(observer.envelopes, isEmpty);
          expect(loader.loadAll([first]), hasLength(1));
        }
      }
    },
  );

  test('a declared async factory is rejected without being invoked', () {
    var invoked = false;
    expect(
      () => SuitePlan.create(
        features: const [],
        glue: [],
        world: () async {
          invoked = true;
          throw StateError('must not be called');
        },
      ),
      throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'world')),
    );
    expect(invoked, isFalse);
  });

  test('synchronous observers see a single published lifecycle', () async {
    late SuitePlan plan;
    Future<void>? replay;
    Future<TestRunResult>? terminal;
    var closes = 0;
    plan = _plan(
      plugins: [
        CallbackPlugin((message) {
          if (message.meta != null) {
            expect(plan.isStarted, isTrue);
            replay = plan.start();
          }
          if (message.testRunFinished != null) terminal = plan.finish();
        }, onClose: () => closes++),
      ],
    );
    final started = plan.start();
    await started;
    expect(replay, same(started));
    final finished = plan.finish();
    expect(plan.start, throwsStateError);
    expect((await finished).success, isTrue);
    expect(terminal, same(finished));
    expect(plan.finish(), same(finished));
    expect(plan.start, throwsStateError);
    expect(closes, 1);
  });

  test(
    'only one host may run a node at a time; late aborts are harmless',
    () async {
      final plan = _plan();
      final node = plan.pickles.first;
      final first = plan.runPickle(node);
      await expectLater(plan.runPickle(node), throwsStateError);
      expect((await first).status, Status.passed);
      plan.abortPickle(node);
      expect((await plan.runPickle(node)).status, Status.passed);
      final result = await plan.finish();
      expect(result.success, isTrue);
      expect(result.testCases, hasLength(2));
    },
  );

  test('hosts can reproduce a reported order', () {
    final names = _plan().pickles.map((p) => p.name).toList();
    for (final order in [
      PickleOrder.defined,
      PickleOrder.reverse,
      RandomOrder(42),
    ]) {
      expect(PickleOrder.parse('$order').apply(names), order.apply(names));
    }
  });

  test('hosts can identify outline rows even without pickle locations', () {
    final plan = _plan();
    final feature = plan.children.single as FeatureNode;
    final rule = feature.children.last as RuleNode;
    final outline = rule.children.first;
    final row = plan.pickles[1];
    expect(row.index!.feature, same(feature.feature));
    expect(
      [feature.keyword, rule.keyword, outline.keyword, row.keyword],
      ['Feature', 'Rule', 'Scenario Outline', 'Scenario Outline'],
    );
    final data = row.pickle.toJson()..remove('location');
    final pickle = messages.Pickle.fromJson(data);
    expect(buildPickleNode(pickle, row.index).location.line, 9);
    final detached = buildPickleNode(pickle, null);
    expect(buildPlanTree([detached]), [same(detached)]);
    final empty = GherkinIndex(messages.GherkinDocument(comments: []));
    expect(empty.scenarioOf(pickle), isNull);
    expect(detached.keyword, 'Scenario');
    expect(detached.location.line, 1);
  });

  test('a parse failure points the host to the offending file and line', () {
    final plan = SuitePlan.create(
      features: [
        const FeatureSource(uri: 'bad.feature', data: '\nnot a feature'),
      ],
      glue: [],
    );
    final node = plan.parseErrors.single;
    expect(node.keyword, 'Feature');
    expect(node.name, 'bad.feature');
    expect(node.location.line, 2);
  });

  test('rejects foreign nodes and starting an unused closed plan', () async {
    final plan = _plan();
    await expectLater(
      plan.runPickle(_plan().pickles.first),
      throwsArgumentError,
    );
    expect(plan.isStarted, isFalse);
    await plan.finish();
    expect(plan.start, throwsStateError);
  });

  test(
    'finishing during startup prevents the waiting scenario from running',
    () async {
      final plan = _plan();
      final rejected = expectLater(
        plan.runPickle(plan.pickles.first),
        throwsStateError,
      );
      final result = await plan.finish();
      await rejected;
      expect(result.success, isFalse);
      expect(result.testCases, isEmpty);
    },
  );

  test(
    'failed setup prevents direct execution but cleanup still runs',
    () async {
      final plan = SuitePlan.create(
        features: [const FeatureSource(uri: 'shop.feature', data: _feature)],
        glue: [BeforeAll(() => throw StateError('offline')), AfterAll(() {})],
      );
      final result = await plan.runPickle(plan.pickles.first);
      expect(result.notRunReason, contains('BeforeAll'));
      expect(result.attempts, 0);
      expect(plan.hookResults.single.status, Status.failed);
      expect((await plan.finish()).success, isFalse);
      expect(plan.hookResults.last.status, Status.passed);
    },
  );

  for (final phase in ['setup', 'step', 'cleanup']) {
    test(
      'engine failure during $phase fails the run and closes plugins',
      () async {
        final platform = _BrokenTimer();
        final collector = CollectingPlugin();
        final plan = SuitePlan.create(
          features: [const FeatureSource(uri: 'shop.feature', data: _feature)],
          glue: [
            ..._glue,
            if (phase == 'setup') BeforeAll(() {}),
            if (phase == 'cleanup') AfterAll(() {}),
          ],
          platform: platform,
          plugins: [collector],
        );
        await plan.start();
        if (phase == 'step') {
          await expectLater(
            plan.runPickle(plan.pickles.first),
            throwsA(same(platform.error)),
          );
        }
        expect(plan.beforeAllFailed, phase == 'setup');
        final result = await plan.finish();
        expect(result.error, same(platform.error));
        expect(result.success, isFalse);
        expect(collector.envelopes.last.testRunFinished!.success, isFalse);
        expect(collector.isClosed, isTrue);
      },
    );
  }

  test(
    'post-body failures preserve the first error and completed steps',
    () async {
      final collector = CollectingPlugin();
      final plan = _plan(plugins: [collector]);
      await plan.runPickle(plan.pickles.first);
      final error = StateError('pending timer');
      plan.recordHostFailure(error, StackTrace.current);
      plan.recordHostFailure(StateError('secondary'), StackTrace.current);
      final result = await plan.finish();
      expect(result.success, isFalse);
      expect(result.error, same(error));
      expect(result.testCases.single.status, Status.passed);
      expect(
        collector.envelopes.last.testRunFinished!.message,
        contains('pending timer'),
      );
      expect(
        () => plan.recordHostFailure(error, StackTrace.current),
        throwsStateError,
      );
    },
  );
  test('arranges pickles into a tree with short names (design §6)', () {
    final plan = _plan();
    expect(plan.children.map(_describe).join('\n'), '''
FeatureNode: Shopping (2)
  PickleNode: Browse (4)
  RuleNode: Payments (7)
    OutlineNode: Pay with <method> (9)
      ExamplesNode: Cards (12)
        PickleNode: Example #1.1: Pay with visa (14)
        PickleNode: Example #1.2: Pay with amex (15)
      ExamplesNode: Examples (18)
        PickleNode: Example #2.1: Pay with cash (20)
    PickleNode: Refund (22)''');
    expect(plan.pickles[1].tags, ['@feature', '@card']);
  });

  test('example rows are only numbered when the name is not parameterised', () {
    final plan = SuitePlan.create(
      features: [
        const FeatureSource(
          uri: 'a.feature',
          data: '''
Feature: f
  Scenario Outline: same name
    Given a step <x>
    Examples:
      | x |
      | 1 |
''',
        ),
      ],
      glue: [Given('a step {int}', (int x) {})],
    );
    expect(plan.pickles.single.displayName, 'Example #1.1');
  });

  group('filters', () {
    test('plan options retain a deep snapshot of the selection and World', () {
      final names = ['Browse'];
      final lines = {
        'features/shop.feature': {4},
      };
      final roles = ['reader'];
      final plan = _plan(
        options: RunOptions(
          names: names,
          lines: lines,
          worldParameters: {'roles': roles},
        ),
      );
      names.clear();
      lines.values.single.clear();
      roles.add('writer');
      final options = plan.options;
      expect(plan.pickles.single.name, 'Browse');
      expect(options.names, ['Browse']);
      expect(options.lines.values.single, {4});
      expect(options.worldParameters['roles'], ['reader']);
      expect(options.names.clear, throwsUnsupportedError);
      expect(options.lines.clear, throwsUnsupportedError);
      expect(options.lines.values.single.clear, throwsUnsupportedError);
      expect(
        (options.worldParameters['roles']! as List<Object?>).clear,
        throwsUnsupportedError,
      );
    });

    List<String> names(SuitePlan plan) => [
      for (final p in plan.pickles) p.name,
    ];

    test('by tag expression', () {
      expect(
        names(_plan(options: const RunOptions(tags: '@card and not @cash'))),
        ['Pay with visa', 'Pay with amex'],
      );
    });

    test('by name', () {
      expect(
        names(_plan(options: const RunOptions(names: ['^Re', 'Browse']))),
        ['Browse', 'Refund'],
      );
    });

    test('by line', () {
      Iterable<String> at(Set<int> lines) => names(
        _plan(options: RunOptions(lines: {'features/shop.feature': lines})),
      );
      expect(at({4}), ['Browse']);
      expect(at({5}), ['Browse'], reason: 'a step line selects its scenario');
      expect(at({15}), ['Pay with amex'], reason: 'an example row');
      expect(at({12}), ['Pay with visa', 'Pay with amex'], reason: 'Examples');
      expect(at({7}), hasLength(4), reason: 'a rule');
      expect(at({2}), hasLength(5), reason: 'the feature');
      expect(at({1}), isEmpty);
    });

    test('filtered pickles are still emitted as messages', () async {
      final collector = CollectingPlugin();
      final plan = _plan(
        options: const RunOptions(tags: '@cash'),
        plugins: [collector],
      );
      await const SerialHost().run(plan);
      expect(collector.envelopes.where((e) => e.pickle != null), hasLength(5));
      expect(
        collector.envelopes.where((e) => e.testCase != null),
        hasLength(1),
      );
    });

    test('reports a trailing escape as an invalid tags option', () {
      expect(
        () => _plan(options: const RunOptions(tags: r'@card\')),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'tags')
              .having((e) => e.message, 'message', contains('Illegal escape')),
        ),
      );
    });

    test('reject invalid options', () {
      expect(
        () => _plan(options: const RunOptions(tags: 'a and')),
        throwsArgumentError,
      );
      expect(
        () => _plan(options: const RunOptions(names: ['('])),
        throwsArgumentError,
      );
      expect(
        () => _plan(options: const RunOptions(retry: -1)),
        throwsArgumentError,
      );
    });
  });

  test('reverse order reverses the tree', () {
    final plan = _plan(options: const RunOptions(order: PickleOrder.reverse));
    expect(
      [for (final p in plan.pickles) p.name],
      ['Refund', 'Pay with cash', 'Pay with amex', 'Pay with visa', 'Browse'],
    );
    final feature = plan.children.single as FeatureNode;
    expect(feature.children.first, isA<RuleNode>());
    expect(feature.children.last, isA<PickleNode>());
  });

  test('parse errors become plan nodes and fail the run', () async {
    final collector = CollectingPlugin();
    final plan = SuitePlan.create(
      features: [
        const FeatureSource(uri: 'bad.feature', data: 'Scenario: no feature\n'),
        const FeatureSource(
          uri: 'good.feature',
          data: 'Feature: g\n  Scenario: s\n    Given a step\n',
        ),
      ],
      glue: _glue,
      plugins: [collector],
    );
    expect(plan.parseErrors.single.uri, 'bad.feature');
    expect(plan.children.first, isA<ParseErrorNode>());
    expect(plan.parseErrors.single.message, contains('expected'));
    final result = await const SerialHost().run(plan);
    expect(result.testCases.single.status, Status.passed);
    expect(result.success, isFalse);
    expect(collector.envelopes.where((e) => e.parseError != null), isNotEmpty);
    expect(collector.envelopes.last.testRunFinished!.success, isFalse);
  });

  test('a plan that never starts writes nothing', () async {
    final collector = CollectingPlugin();
    final plan = _plan(plugins: [collector]);
    final result = await plan.finish();
    expect(collector.envelopes, isEmpty);
    expect(collector.isClosed, isTrue);
    expect(result.testCases, isEmpty);
  });

  test('emits messages in the documented order (design §7.1)', () async {
    final run = await runFeature(
      'Feature: f\n  Scenario: s\n    Given a step\n',
      [BeforeAll(() {}), ..._glue, AfterAll(() {})],
    );
    final types = [for (final e in run.envelopes) e.toJson().keys.single];
    expect(types, [
      'meta',
      'source',
      'gherkinDocument',
      'pickle',
      'hook',
      'stepDefinition',
      'hook',
      'testRunStarted',
      'testRunHookStarted',
      'testRunHookFinished',
      'testCase',
      'testCaseStarted',
      'testStepStarted',
      'testStepFinished',
      'testCaseFinished',
      'testRunHookStarted',
      'testRunHookFinished',
      'testRunFinished',
    ]);
    final meta = run.envelopes.first.meta!;
    expect(meta.protocolVersion, protocolVersion);
    expect(meta.implementation.name, 'cucumber-dart');
  });

  test('uses deterministic static IDs by default', () {
    String firstPickleId() => _plan().pickles.first.pickle.id;
    expect(firstPickleId(), firstPickleId());
  });

  test('runPickle starts the run and reports results', () async {
    final plan = _plan();
    final result = await plan.runPickle(plan.pickles.first);
    expect(plan.isStarted, isTrue);
    expect(result.status, Status.passed);
    expect(result.ran, isTrue);
    expect(result.attempts, 1);
    final runResult = await plan.finish();
    expect(runResult.success, isTrue);
    expect(() => plan.runPickle(plan.pickles.last), throwsStateError);
  });

  test(
    'finishing a suspended case balances messages and revokes execution',
    () async {
      final collector = CollectingPlugin();
      final gate = Completer<void>();
      var later = false;
      final plan = SuitePlan.create(
        features: [
          const FeatureSource(
            uri: 'a.feature',
            data: 'Feature: f\n Scenario: s\n  Given a\n  Then b\n',
          ),
        ],
        glue: [Given('a', () => gate.future), Then('b', () => later = true)],
        plugins: [collector],
      );
      await plan.start();
      final pending = plan.runPickle(plan.pickles.single);
      final result = await plan.finish();
      expect(result.success, isFalse);
      expect((await pending).status, Status.failed);
      gate.complete();
      expect(later, isFalse);
      expect(
        collector.envelopes.where((e) => e.testCaseFinished != null),
        hasLength(1),
      );
      expect(
        collector.envelopes.where((e) => e.testStepFinished != null),
        hasLength(1),
      );
      expect(collector.envelopes.last.testRunFinished!.success, isFalse);
    },
  );

  test(
    'host interruption cannot overwrite an already expired deadline',
    () async {
      final plan = SuitePlan.create(
        features: [
          const FeatureSource(
            uri: 'slow.feature',
            data: 'Feature: f\n Scenario: s\n  Given wait',
          ),
        ],
        glue: [Given('wait', () => Completer<void>().future)],
        options: const RunOptions(attemptTimeout: Duration.zero, retry: 1),
      );
      await plan.start();
      final node = plan.pickles.single;
      // Deliver the host interruption in the same event turn as the real
      // deadline, before the cancelled step's continuation can run.
      final result = await runZoned(
        () => plan.runPickle(node),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              parent.createTimer(zone, duration, () {
                callback();
                plan.abortPickle(node);
              }),
        ),
      );
      expect(result.attempts, 1);
      expect(result.steps.single.error, isA<TimeoutException>());
      expect((await plan.finish()).success, isFalse);
    },
  );

  test('an attempt deadline interrupts hung work before retrying', () async {
    var attempts = 0;
    final run = await runFeature(
      'Feature: f\n Scenario: s\n  Given a\n',
      [
        Given('a', () async {
          if (++attempts == 1) await Completer<void>().future;
        }),
      ],
      options: const RunOptions(
        retry: 1,
        attemptTimeout: Duration(milliseconds: 30),
      ),
    );
    expect(attempts, 2);
    expect(run.result.success, isTrue);
    expect(run.stepResults.first.exception!.type, 'TimeoutException');
  });

  test('rejects duplicate plugin ownership before any delivery', () {
    final plugin = CollectingPlugin();
    expect(
      () => SuitePlan.create(features: [], glue: [], plugins: [plugin, plugin]),
      throwsArgumentError,
    );
    expect(plugin.envelopes, isEmpty);
    expect(plugin.isClosed, isFalse);
  });

  test('a broken plugin cannot prevent cleanup or other reports', () async {
    final collector = CollectingPlugin();
    final calls = <String>[];
    final plan = SuitePlan.create(
      features: [const FeatureSource(uri: 'shop.feature', data: _feature)],
      glue: [..._glue, AfterAll(() => calls.add('after'))],
      plugins: [
        CallbackPlugin(
          (e) {
            if (e.testCaseStarted != null) {
              calls.add('write');
              throw StateError('write failed');
            }
          },
          onClose: () async {
            calls.add('close');
            throw StateError('close failed');
          },
        ),
        collector,
      ],
    );
    final result = await const SerialHost().run(plan);
    expect(result.success, isFalse);
    expect(result.pluginErrors, hasLength(2));
    expect(result.error.toString(), contains('write failed'));
    expect(calls, ['write', 'after', 'close']);
    expect(collector.isClosed, isTrue);
    expect(collector.envelopes.last.testRunFinished!.success, isFalse);
  });

  test(
    'async plugins drain in order and report failures before finish',
    () async {
      final seen = <String>[];
      final collector = CollectingPlugin();
      final result = await const SerialHost().run(
        _plan(
          plugins: [
            CallbackPlugin((event) async {
              if (event.meta != null) {
                await Future<void>.delayed(Duration.zero);
                seen.add('meta');
              }
              if (event.testCaseStarted != null) {
                throw StateError('async write');
              }
            }, onClose: () => seen.add('close')),
            collector,
          ],
        ),
      );
      expect(seen, ['meta', 'close']);
      expect(
        result.pluginErrors.single.error.toString(),
        contains('async write'),
      );
      expect(collector.envelopes.last.testRunFinished!.success, isFalse);
    },
  );

  test('a close-only failure also fails the returned result', () async {
    final collector = CollectingPlugin();
    final result = await const SerialHost().run(
      _plan(
        plugins: [
          CallbackPlugin((_) {}, onClose: () => throw StateError('close')),
          collector,
        ],
      ),
    );
    expect(result.success, isFalse);
    expect(collector.isClosed, isTrue);
  });

  test(
    'once started, runPickle only uses the microtasks of its zone',
    () async {
      // Like flutter_test's fake-async zone: microtasks scheduled in the zone
      // only run when the zone flushes them.
      final queue = <void Function()>[];
      final zone = Zone.current.fork(
        specification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, task) => queue.add(task),
        ),
      );
      final plan = _plan();
      await plan.start();
      TestCaseResult? result;
      zone.run(() {
        plan.runPickle(plan.pickles.first).then((r) => result = r);
      });
      while (queue.isNotEmpty) {
        queue.removeAt(0)();
      }
      expect(result?.status, Status.passed);
      await plan.finish();
    },
  );
}
