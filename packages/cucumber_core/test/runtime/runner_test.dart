import 'dart:async';

import 'package:cucumber_core/engine.dart';
import 'package:cucumber_core/src/expressions/parameter_types.dart';
import 'package:cucumber_core/src/glue/support_code_library.dart';
import 'package:cucumber_core/src/runtime/message_bus.dart';
import 'package:cucumber_core/src/runtime/snippets.dart';
import 'package:cucumber_core/src/runtime/test_case_assembler.dart';
import 'package:cucumber_core/src/runtime/test_case_runner.dart'
    show StepArityException, TestCaseRunner, TransformerResultException;
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:test/test.dart';

import '../support.dart';

class CountingWorld extends World {
  CountingWorld() {
    instances++;
  }

  static int instances = 0;
  int value = 0;
}

class User {
  User(this.name);
  final String name;
}

void main() {
  setUp(() => CountingWorld.instances = 0);

  const scenario = 'Feature: f\n Scenario: browse\n  Given open';

  test('retained World getters expire across retries and teardown', () async {
    final reads = <Object Function()>[];
    void checkExpired() {
      for (final read in reads) {
        expect(read, throwsStateError);
      }
    }

    final run = await runFeature(scenario, [
      Given('open', (DefaultWorld world) async {
        await Future<void>.value();
        checkExpired();
        reads.add(Zone.current.bindCallback(() => world.scenario));
        reads.add(Zone.current.bindCallback(() => world.parameters));
        if (world.scenario.attempt == 0) throw StateError('retry');
      }),
      AfterAll(checkExpired),
    ], options: const RunOptions(retry: 1));
    expect(run.result.success, isTrue);
    expect(reads, hasLength(4));
    checkExpired();
  });

  test(
    'scenario attachments cannot claim the World error media type',
    () async {
      final run = await runFeature(scenario, [
        Given(
          'open',
          () =>
              attach('example', mediaType: 'text/x.cucumber.world-error+plain'),
        ),
      ]);
      expect(
        run.result.testCases.single.decisiveStep!.error,
        isA<ArgumentError>(),
      );
      expect(run.attachments, isEmpty);
    },
  );

  test(
    'replaying a node preserves results and restarts attempt numbering',
    () async {
      final attempts = <int>[];
      final events = CollectingPlugin();
      final plan = SuitePlan.create(
        features: [const FeatureSource(uri: 'a.feature', data: scenario)],
        options: const RunOptions(retry: 1),
        plugins: [events],
        glue: [
          Before.scenario((s) => attempts.add(s.attempt)),
          Given('open', () {
            if (attempts.length <= 2) throw StateError('boom');
            skipScenario();
          }),
        ],
      );
      final node = plan.pickles.single;
      final first = await plan.runPickle(node);
      final second = await plan.runPickle(node);
      expect(first.steps.clear, throwsUnsupportedError);
      expect(second.steps.clear, throwsUnsupportedError);
      final result = await plan.finish();
      expect(result.success, isFalse);
      expect(result.testCases, [first, second]);
      expect(first.decisiveStep!.error, isA<StateError>());
      expect(second.status, Status.skipped);
      expect(attempts, [0, 1, 0]);
      expect(
        events.envelopes.map((e) => e.testCase?.id).nonNulls.toSet(),
        hasLength(2),
      );
    },
  );

  test('composed parameter keeps both legacy regexp captures', () async {
    final received = <String>[];
    final run = await runFeature('Feature: f\n Scenario: s\n  Given ak<b>', [
      ParameterType<String>(
        'pair',
        r'(a\k<)(b>)',
        (String a, String b) => '$a:$b',
      ),
      Given('{pair}', (String value) => received.add(value)),
    ]);
    expect(run.result.success, isTrue);
    expect(received, ['ak<:b>']);
  });

  test(
    'retry budgets are unused for passed, skipped and undefined cases',
    () async {
      for (final (status, glue) in [
        (Status.passed, [Given('open', () {})]),
        (Status.skipped, [Given('open', () => skipScenario('closed'))]),
        (Status.undefined, <Glue>[]),
      ]) {
        final run = await runFeature(
          scenario,
          glue,
          options: const RunOptions(retry: 2),
        );
        final result = run.result.testCases.single;
        expect(result.status, status);
        expect(result.attempts, 1);
        expect(
          run.envelopes
              .map((e) => e.testCaseFinished)
              .nonNulls
              .single
              .willBeRetried,
          isFalse,
        );
      }
    },
  );

  test('snippets order multiline arguments by their Messages indexes', () {
    const step = messages.PickleStep(
      id: 'upload',
      astNodeIds: [],
      text: 'upload',
      argument: messages.PickleStepArgument(
        docString: messages.PickleDocString(content: 'body', argumentIndex: 0),
        dataTable: messages.PickleTable(rows: [], argumentIndex: 1),
      ),
    );
    expect(
      SnippetGenerator(ParameterTypes()).generate(step),
      contains('(DocString docString, DataTable dataTable)'),
    );
  });

  test('suggestions respect the body limit including World and multiline', () {
    final generator = SnippetGenerator(
      ParameterTypes(),
      worldTypeName: 'CountingWorld',
    );
    messages.PickleStep step(int count) => messages.PickleStep(
      id: 'limit',
      astNodeIds: const [],
      text: List.filled(count, '1').join(' '),
      argument: const messages.PickleStepArgument(
        docString: messages.PickleDocString(content: 'body', argumentIndex: 0),
        dataTable: messages.PickleTable(rows: [], argumentIndex: 1),
      ),
    );
    expect(generator.generate(step(9)), contains('int int9, DocString'));
    expect(
      generator.generateAll(step(10)).single,
      startsWith(
        r"Given(RegExp('^1 1 1 1 1 1 1 1 1 1\$'), "
        '(CountingWorld world, DocString docString, DataTable dataTable) {',
      ),
    );
  });

  test(
    'over-limit suggestions match literal step text without captures',
    () async {
      const text = r"I've ($) 1 2 3 4 5 6 7 8 9 10 11 12 13";
      const feature = 'Feature: f\n Scenario: s\n  Given $text';
      final run = await runFeature(feature, []);
      expect(
        run.result.testCases.single.snippets.single,
        startsWith(
          r"Given(RegExp('^I\'ve \\(\\\$\\) 1 2 3 4 5 6 7 8 9 10 11 12 13\$'), () {",
        ),
      );
      final matched = await runFeature(feature, [
        Given(RegExp('^I\'ve \\(\\\$\\) 1 2 3 4 5 6 7 8 9 10 11 12 13\$'), () {
          throw PendingException();
        }),
      ]);
      expect(matched.statuses.single, [Status.pending]);
    },
  );

  test(
    'late errors fail the run without attaching to a finished case',
    () async {
      final release = Completer<void>();
      final error = StateError('background failed');
      final collector = CollectingPlugin();
      final plan = SuitePlan.create(
        features: [const FeatureSource(uri: 'open.feature', data: scenario)],
        glue: [
          Given('open', () {
            unawaited(release.future.then<void>((_) => throw error));
          }),
        ],
        plugins: [collector],
      );
      expect((await plan.runPickle(plan.pickles.single)).status, Status.passed);
      release.complete();
      await Future<void>.delayed(Duration.zero);
      expect((await plan.finish()).success, isFalse);
      expect(
        collector.envelopes.last.testRunFinished!.message,
        contains('background failed'),
      );
      expect(collector.envelopes.map((e) => e.attachment).nonNulls, isEmpty);
    },
  );

  test(
    'a preferred regexp transformer wins in either registration order',
    () async {
      final preferred = ParameterType<String>.single(
        'door',
        'open',
        (s) => 'door:$s',
        preferForRegexpMatch: true,
      );
      final other = ParameterType<String>.single(
        'state',
        'open',
        (s) => 'state:$s',
      );
      for (final types in [
        [preferred, other],
        [other, preferred],
      ]) {
        String? received;
        final run = await runFeature(scenario, [
          ...types,
          Given(RegExp('(open)'), (String value) => received = value),
        ]);
        expect(run.result.success, isTrue);
        expect(received, 'door:open');
      }
    },
  );

  test(
    'a transformer resolving after interruption cannot invoke its step',
    () async {
      final entered = Completer<void>();
      final release = Completer<String>();
      var calls = 0;
      final plan = SuitePlan.create(
        features: [const FeatureSource(uri: 'door.feature', data: scenario)],
        glue: [
          ParameterType<String>.single('action', 'open', (text) {
            entered.complete();
            return release.future;
          }),
          Given('{action}', (String action) => calls++),
        ],
      );
      await plan.start();
      final node = plan.pickles.single;
      final pending = plan.runPickle(node);
      await entered.future;
      plan.abortPickle(node);
      release.complete('open');
      expect((await pending).status, Status.failed);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      expect((await plan.finish()).success, isFalse);
    },
  );

  test('an expired attempt cannot invoke further hooks', () async {
    var cleaned = false;
    final run = await runFeature(scenario, [
      Given('open', () => Completer<void>().future),
      After(() => cleaned = true),
    ], options: const RunOptions(attemptTimeout: Duration.zero));
    final steps = run.result.testCases.single.steps;
    expect(steps.first.error, isA<TimeoutException>());
    expect(steps.last.error, same(steps.first.error));
    expect(cleaned, isFalse);
  });

  test(
    'a standalone pickle uses its step type when no AST is available',
    () async {
      final ids = IdScheme.incrementing();
      final pickle = SuitePlan.create(
        features: [const FeatureSource(uri: 'a.feature', data: scenario)],
        glue: [],
      ).pickles.single.pickle;
      final library = SupportCodeLibrary.load<DefaultWorld>([
        Given('open', () {}),
      ], ids: ids);
      final bus = MessageBus();
      await bus.start();
      addTearDown(bus.close);
      final runner = TestCaseRunner(
        library: library,
        bus: bus,
        ids: ids,
        platform: const CucumberPlatform(),
        worldFactory: DefaultWorld.new,
        snippets: SnippetGenerator(library.parameterTypes),
      );
      final result = await runner.run(
        TestCaseAssembler(library, ids).assemble(pickle),
        interrupted: () => false,
      );
      expect(result.steps.single.description, 'Given open');
      expect(result.steps.single.location, 'a.feature:2');
    },
  );

  test(
    'a failed World factory fails the first step and skips cleanup without a World',
    () async {
      final error = StateError('connection refused');
      final run = await runFeature<CountingWorld>(scenario, [
        Given('open', () => fail('no World')),
        After(() => fail('no cleanup')),
      ], world: () => throw error);
      expect(run.statuses.single, [Status.failed, Status.skipped]);
      final step = run.result.testCases.single.decisiveStep!;
      expect(step.error, same(error));
      expect('$step', 'FAILED World creation (features/test.feature:3)');
      expect(
        run.attachments.single.body,
        contains('World creation failed: $error'),
      );
    },
  );

  test(
    'hooks report the pickle and step and reject attachments after completion',
    () async {
      late Scenario saved;
      late void Function() lateLog;
      final run = await runFeature(scenario, [
        BeforeAll.run((run) {
          run.log('starting');
          run.link('https://example.org', title: 'run');
          lateLog = Zone.current.bindCallback(() => run.log('late'));
        }),
        BeforeStep((World world, Step step) {
          saved = step.scenario;
          expect(world.scenario, same(saved));
          saved.link('https://example.org/${step.line}', title: '$saved $step');
        }),
        Given('open', () {}),
      ]);
      expect(run.result.success, isTrue);
      expect(saved.id, run.result.testCases.single.pickle.id);
      final [log, link, step] = run.attachments;
      expect(log.body, 'starting');
      expect(log.testRunHookStartedId, isNotNull);
      expect(link.testRunHookStartedId, log.testRunHookStartedId);
      expect(link.fileName, 'run');
      expect(step.fileName, 'Scenario(browse) Step(Given open)');
      expect(step.body, 'https://example.org/3');
      expect(step.testStepId, isNotNull);
      expect(lateLog, throwsStateError);
      expect(() => saved.log('too late'), throwsStateError);
    },
  );

  test(
    'an undefined wildcard with a table suggests a Given with a DataTable',
    () async {
      final run = await runFeature(
        'Feature: f\n Scenario: s\n  * stock\n    | tea |',
        [],
      );
      expect(
        run.result.testCases.single.snippets.single,
        contains("Given('stock', (DataTable dataTable)"),
      );
    },
  );

  test(
    'a valid table layout cannot supply a World when the table is missing',
    () async {
      final glue = [Given('open', (DataTable data) {})];
      final dry = await runFeature(
        scenario,
        glue,
        options: const RunOptions(dryRun: true),
      );
      expect(dry.result.success, isTrue);
      expect(dry.result.testCases.single.status, Status.skipped);
      final run = await runFeature(scenario, glue);
      expect(
        run.result.testCases.single.decisiveStep!.error,
        isA<StepArityException>().having(
          (e) => e.toString(),
          'reason',
          allOf(
            contains('must accept the World'),
            contains('missing data table or doc string'),
          ),
        ),
      );
    },
  );

  test(
    'an extra table shifts the expression argument into the World slot',
    () async {
      final run = await runFeature(
        'Feature: f\n Scenario: s\n  Given open 1\n   | a |',
        [Given('open {int}', (DefaultWorld world, int n) {})],
      );
      expect(
        run.result.testCases.single.decisiveStep!.error.toString(),
        contains('unexpected data table or doc string'),
      );
    },
  );

  test(
    'optional captures need nullable parameters on steps and transformers',
    () async {
      final raw = await runFeature(scenario, [
        Given(RegExp(r'^open( now)?$'), (String time) {}),
      ]);
      expect(
        raw.result.testCases.single.decisiveStep!.error.toString(),
        contains('Make step parameter 1 nullable'),
      );
      final typed = await runFeature(scenario, [
        ParameterType<String>(
          'action',
          r'open( now)?',
          (World w, String time) => time,
        ),
        Given('{action}', (String action) {}),
      ]);
      expect(
        typed.result.testCases.single.decisiveStep!.error.toString(),
        contains('String? parameter at position 2'),
      );
    },
  );

  test(
    'typed hooks receive context even for broad or optional callbacks',
    () async {
      final seen = <String>[];
      final run = await runFeature(
        '''
Feature: Hooks
  @shop
  Scenario: Browse
    Given open
''',
        [
          BeforeAll.run((run) => run.parameters['shop'] = 'open'),
          Before(
            (Object value) =>
                seen.add(value is DefaultWorld ? 'world' : 'other'),
          ),
          Before.scenario((Object value) => seen.add((value as Scenario).name)),
          Before.scenario((s) => seen.add(s.name), tags: '@other'),
          BeforeStep.step((step) async {
            await Future<void>.value();
            seen.add(step.text);
          }),
          Given('open', () => seen.add('body')),
          AfterStep.step((step) => seen.add(step.status.name)),
          After.scenario(([Scenario? s]) => seen.add(s!.name)),
          AfterAll.run((run) => seen.add(run.parameters['shop']! as String)),
        ],
      );
      expect(run.result.success, isTrue);
      expect(seen, [
        'world',
        'Browse',
        'open',
        'body',
        'passed',
        'Browse',
        'open',
      ]);
    },
  );

  group('dry run', () {
    test('runs no user code but reports undefined steps', () async {
      final calls = <String>[];
      final run = await runFeature(
        '''
Feature: f
  Scenario: s
    Given a defined step
    And an undefined step
''',
        [
          BeforeAll(() => calls.add('beforeAll')),
          Before(() => calls.add('before')),
          Given('a defined step', () => calls.add('step')),
          After(() => calls.add('after')),
          AfterAll(() => calls.add('afterAll')),
        ],
        world: CountingWorld.new,
        options: const RunOptions(dryRun: true),
      );
      expect(calls, isEmpty);
      expect(CountingWorld.instances, 0);
      expect(run.statuses.single, [
        Status.skipped,
        Status.skipped,
        Status.undefined,
        Status.skipped,
      ]);
      expect(run.result.hooks.map((h) => h.status), [
        Status.skipped,
        Status.skipped,
      ]);
      expect(
        run.envelopes.where((e) => e.testRunHookStarted != null),
        hasLength(2),
      );
      expect(run.result.success, isFalse);
    });
  });

  test(
    'a hidden async World fails each attempt without leaking errors',
    () async {
      var calls = 0;
      Object create() {
        calls++;
        return calls == 1
            ? Future<CountingWorld>.error(StateError('factory error'))
            : Future.value(CountingWorld());
      }

      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given red',
        [Given('red', () => fail('invalid World reached the body'))],
        world: create,
        options: const RunOptions(retry: 1),
      );
      expect(calls, 2);
      expect(run.result.success, isFalse);
      expect(
        run.result.testCases.single.steps.single.error.toString(),
        contains('synchronous'),
      );
      expect(
        run.stepResults.map((s) => s.status),
        List.filled(2, messages.TestStepResultStatus.failed),
      );
      expect(run.envelopes.last.testRunFinished!.success, isFalse);
    },
  );

  test(
    'pattern lists are snapshots and direct steps retain Unicode semantics',
    () async {
      final patterns = ['red'];
      final color = ParameterType<String>('color', patterns, (String s) => s);
      patterns[0] = 'blue';
      expect((color.regexp as List<Object?>).clear, throwsUnsupportedError);
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given red\n    Then 🥒',
        [
          color,
          Given('{color}', (String s) => expect(s, 'red')),
          Then(RegExp(r'^.$', unicode: true), () {}),
        ],
      );
      expect(run.statuses.single, [Status.passed, Status.passed]);
    },
  );

  test('empty scenario retains World creation failure and stack', () async {
    final error = StateError('factory');
    final run = await runFeature<World>(
      'Feature: f\n Scenario: empty\n',
      [],
      world: () => throw error,
    );
    final failure = run.result.testCases.single.decisiveStep!;
    expect(failure.error, same(error));
    expect(failure.stackTrace, isNotNull);
    expect(run.attachments.single.body, contains('World creation failed'));
    expect(run.stepResults, isEmpty);
    expect(run.result.success, isFalse);
  });

  group('step hooks', () {
    for (final status in [Status.skipped, Status.pending, Status.failed]) {
      test('$status stops guards and body but preserves cleanup', () async {
        final seen = <Object>[];
        final run = await runFeature(
          'Feature: f\n  Scenario: s\n    Given guarded\n    And later\n',
          [
            BeforeStep(() {
              if (status == Status.skipped) skipScenario('stop');
              if (status == Status.pending) pending();
              throw StateError('failed guard');
            }),
            BeforeStep(() => seen.add('second guard')),
            Given('guarded', () => seen.add('body')),
            Given('later', () => seen.add('later')),
            AfterStep((Step step) => seen.add(step.status)),
            After(() => seen.add('cleanup')),
          ],
        );
        expect(seen, [status, 'cleanup']);
        expect(run.statuses.single, [status, Status.skipped, Status.passed]);
        expect(
          run.stepResults.map((step) => Status.fromMessage(step.status)),
          run.statuses.single,
        );
        expect(run.envelopes.last.testRunFinished!.success, !status.isFailure);
      });
    }

    test('fold into the step result and see its outcome', () async {
      final seen = <String>[];
      final run = await runFeature(
        '''
Feature: f
  @tagged
  Scenario: s
    Given a step
''',
        [
          BeforeStep((Step s) {
            seen.add('before ${s.text} ${s.status.name}');
            s.scenario.log('from BeforeStep');
          }),
          Given('a step', () => seen.add('step')),
          AfterStep(
            (Step s) =>
                seen.add('after ${s.keyword}${s.text} ${s.status.name}'),
          ),
          AfterStep((Step s) => seen.add('not run'), tags: '@other'),
        ],
      );
      expect(seen, [
        'before a step unknown',
        'step',
        'after Given a step passed',
      ]);
      expect(run.statuses.single, [Status.passed]);
      final stepId = run.envelopes
          .firstWhere((e) => e.testCase != null)
          .testCase!
          .testSteps
          .single
          .id;
      expect(run.attachments.single.testStepId, stepId);
      expect(
        run.envelopes.where((e) => e.hook != null).map((e) => e.hook!.type),
        [
          messages.HookType.beforeTestStep,
          messages.HookType.afterTestStep,
          messages.HookType.afterTestStep,
        ],
      );
    });

    test('a failing BeforeStep skips the step body', () async {
      var ran = false;
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a step\n',
        [
          BeforeStep(() => throw StateError('nope')),
          Given('a step', () => ran = true),
        ],
      );
      expect(ran, isFalse);
      expect(run.statuses.single, [Status.failed]);
      expect(run.result.testCases.single.steps.single.error, isA<StateError>());
    });
  });

  group('user code', () {
    test(
      'a late error fails the run and stays on its originating step',
      () async {
        final gate = Completer<void>();
        final run = await runFeature(
          'Feature: f\n Scenario: s\n  Given a\n  Then b\n',
          [
            Given('a', () {
              Timer.run(() {
                gate.complete();
                throw StateError('late');
              });
            }),
            Then('b', () => gate.future),
          ],
        );
        expect(run.result.success, isFalse);
        expect(run.envelopes.last.testRunFinished!.success, isFalse);
        expect(run.result.error.toString(), contains('late'));
        final first = run.envelopes
            .map((e) => e.testStepStarted)
            .nonNulls
            .first;
        expect(run.attachments.single.testStepId, first.testStepId);
      },
    );

    test('late run-hook errors cannot silently pass', () async {
      final gate = Completer<void>();
      final run = await runFeature('Feature: f\n Scenario: s\n  Given a\n', [
        BeforeAll(() {
          Timer.run(() {
            gate.complete();
            throw StateError('late hook');
          });
        }),
        Given('a', () => gate.future),
      ]);
      expect(run.result.error.toString(), contains('late hook'));
      expect(run.result.success, isFalse);
    });

    test(
      'the enclosing error zone receives errors after run closure',
      () async {
        final received = <Object>[];
        final failure = StateError('after close');
        final trigger = Completer<void>();
        await runZonedGuarded(() async {
          await runFeature('Feature: f\n Scenario: s\n  Given a\n', [
            Given('a', () {
              unawaited(trigger.future.then<void>((_) => throw failure));
            }),
          ]);
        }, (error, stack) => received.add(error));
        trigger.complete();
        // The trigger and uncaught error propagate through microtasks.
        // Wait for the next event even if a broken runner loses the error.
        await Future<void>.delayed(Duration.zero);
        expect(received, [same(failure)]);
      },
    );

    test('retains secondary failures as step attachments', () async {
      final primary = StateError('primary');
      final run = await runFeature('Feature: f\n Scenario: s\n  Given a\n', [
        Given('a', () => throw primary),
        AfterStep(() => throw StateError('cleanup')),
      ]);
      expect(run.result.testCases.single.decisiveStep!.error, same(primary));
      expect(run.attachments.single.body, contains('cleanup'));
      expect(run.attachments.single.testStepId, isNotNull);
    });

    test('times out', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a slow step\n',
        [
          Given(
            'a slow step',
            () => Future<void>.delayed(const Duration(seconds: 5)),
            timeout: const Duration(milliseconds: 20),
          ),
        ],
      );
      expect(
        run.result.testCases.single.steps.single.error,
        isA<TimeoutException>(),
      );
      expect(
        run.result.testCases.single.steps.single.stackTrace.toString(),
        isNotEmpty,
      );
    });

    test('uncaught asynchronous errors fail the running step', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a leaky step\n    And another\n',
        [
          Given('a leaky step', () async {
            unawaited(Future<void>(() => throw StateError('leaked')));
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }),
          Given('another', () {}),
        ],
      );
      expect(run.statuses.single, [Status.failed, Status.skipped]);
      expect(run.result.testCases.single.steps.first.error, isA<StateError>());
    });

    test('failure messages end with the Gherkin step frame', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a failing step\n',
        [Given('a failing step', () => throw StateError('boom'))],
        uri: 'features/fail.feature',
      );
      final result = run.stepResults.single;
      expect(result.status, messages.TestStepResultStatus.failed);
      expect(result.exception!.type, 'StateError');
      expect(result.exception!.message, 'Bad state: boom');
      expect(result.message, startsWith('Bad state: boom\n'));
      expect(result.message, endsWith('features/fail.feature:3'));
      expect(result.message, isNot(contains('package:cucumber_core')));
    });

    test('pending and skipScenario carry their messages', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: a\n    Given todo\n  Scenario: b\n    Given skipped\n',
        [
          Given('todo', () => pending('later')),
          Given('skipped', () => skipScenario('not today')),
        ],
      );
      expect(run.statuses, [
        [Status.pending],
        [Status.skipped],
      ]);
      expect(run.stepResults.map((r) => r.message), ['later', 'not today']);
      expect(run.result.success, isFalse);
    });
  });

  group('afterUserCode', () {
    const feature = '''
Feature: f
  Scenario: s
    Given a step
    And another step
''';

    test('runs after each step and hook body, in its context', () async {
      final calls = <String>[];
      var last = '';
      await runFeature(
        feature,
        [
          BeforeAll(() => last = 'beforeAll'),
          Before(() => last = 'before'),
          BeforeStep(() => last = 'beforeStep'),
          Given('a step', () async {
            await Future<void>.delayed(Duration.zero);
            last = 'step';
          }),
          Given('another step', () => last = 'another'),
          AfterStep(() => last = 'afterStep'),
          After(() => last = 'after'),
          AfterAll(() => last = 'afterAll'),
        ],
        afterUserCode: () {
          calls.add(last);
          // The context of the user code is still current: this attaches
          // to the step or hook.
          log('checked $last');
        },
      );
      expect(calls, [
        'beforeAll',
        'before',
        'beforeStep',
        'step',
        'afterStep',
        'beforeStep',
        'another',
        'afterStep',
        'after',
        'afterAll',
      ]);
    });

    test('an error it throws fails the step', () async {
      var checks = 0;
      final run = await runFeature(
        feature,
        [Given('a step', () {}), Given('another step', () {})],
        afterUserCode: () {
          if (++checks == 1) throw StateError('caught by the framework');
        },
      );
      expect(run.statuses.single, [Status.failed, Status.skipped]);
      final step = run.result.testCases.single.steps.first;
      expect(step.error, isA<StateError>());
      expect(
        run.stepResults.first.message,
        contains('caught by the framework'),
      );
    });

    test('an asynchronous error fails a hook, folded into the step', () async {
      var inHook = false;
      final run = await runFeature(
        feature,
        [
          Given('a step', () {}),
          Given('another step', () {}),
          AfterStep(() => inHook = true),
        ],
        afterUserCode: () async {
          await Future<void>.delayed(Duration.zero);
          if (inHook) {
            inHook = false;
            throw StateError('in a hook');
          }
        },
      );
      expect(run.statuses.single, [Status.failed, Status.skipped]);
      expect(
        run.result.testCases.single.steps.first.error,
        isA<StateError>().having((e) => e.message, 'message', 'in a hook'),
      );
    });

    test('fails test-run hooks', () async {
      var inBeforeAll = false;
      final run = await runFeature(
        feature,
        [
          BeforeAll(() => inBeforeAll = true),
          Given('a step', () {}),
          Given('another step', () {}),
        ],
        afterUserCode: () {
          if (inBeforeAll) throw StateError('in BeforeAll');
        },
      );
      expect(run.result.hooks.single.status, Status.failed);
      expect(run.result.testCases, isEmpty);
      expect(run.result.success, isFalse);
    });

    test('is not called when the body throws, or in a dry run', () async {
      var checks = 0;
      final run = await runFeature(feature, [
        Given('a step', () => throw StateError('step')),
        Given('another step', () {}),
        After(() => pending()),
      ], afterUserCode: () => checks++);
      expect(run.statuses.single, [
        Status.failed,
        Status.skipped,
        Status.pending,
      ]);
      expect(checks, 0);

      await runFeature(
        feature,
        [Given('a step', () {}), Given('another step', () {})],
        options: const RunOptions(dryRun: true),
        afterUserCode: () => checks++,
      );
      expect(checks, 0);
    });
  });

  group('World', () {
    test('a new World is created for every attempt', () async {
      final worlds = <CountingWorld>[];
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a flaky step\n',
        [
          Given('a flaky step', (CountingWorld w) {
            worlds.add(w);
            w.value++;
            if (worlds.length < 3) throw StateError('flaky');
          }),
        ],
        world: CountingWorld.new,
        options: const RunOptions(retry: 2),
      );
      expect(run.result.success, isTrue);
      expect(run.result.testCases.single.attempts, 3);
      expect(worlds.toSet(), hasLength(3));
      expect(worlds.map((w) => w.value), [1, 1, 1]);
      final starts = run.envelopes.map((e) => e.testCaseStarted).nonNulls;
      expect(starts.map((s) => s.attempt), [0, 1, 2]);
      expect(starts.map((s) => s.id).toSet(), hasLength(3));
      expect(starts.map((s) => s.testCaseId).toSet(), [
        run.envelopes.map((e) => e.testCase).nonNulls.single.id,
      ]);
      expect(
        run.envelopes
            .map((e) => e.testCaseFinished)
            .nonNulls
            .map((f) => f.testCaseStartedId),
        starts.map((s) => s.id),
      );
      expect(
        run.envelopes
            .where((e) => e.testCaseFinished != null)
            .map((e) => e.testCaseFinished!.willBeRetried),
        [true, true, false],
      );
    });

    test('world parameters are copied per attempt after BeforeAll', () async {
      final seen = <Object?>[];
      await runFeature(
        'Feature: f\n  Scenario: a\n    Given a step\n  Scenario: b\n    Given a step\n',
        [
          BeforeAll(
            (TestRun run) =>
                (run.parameters['list']! as List).add('fromBeforeAll'),
          ),
          Given('a step', (World w) {
            seen.add([...w.parameters['list']! as List]);
            (w.parameters['list']! as List).add('leak');
          }),
        ],
        options: const RunOptions(
          worldParameters: {
            'list': ['initial'],
          },
        ),
      );
      expect(seen, [
        ['initial', 'fromBeforeAll'],
        ['initial', 'fromBeforeAll'],
      ]);
    });

    test('After hooks see the scenario status and error', () async {
      late Scenario seen;
      Object? status;
      await runFeature(
        '''
Feature: f
  @smoke
  Scenario: failing one
    Given a failing step
''',
        [
          Given('a failing step', () => throw ArgumentError('bad')),
          After((Scenario s) {
            seen = s;
            status = s.status;
          }),
        ],
      );
      expect(status, Status.failed);
      expect(seen.isFailed, isTrue);
      expect(seen.error, isA<ArgumentError>());
      expect(seen.name, 'failing one');
      expect(seen.tags, ['@smoke']);
      expect(seen.line, 3);
      expect(seen.uri, 'features/test.feature');
      expect(seen.attempt, 0);
      expect(seen.language, 'en');
    });

    test('World members only work while a scenario runs', () {
      expect(() => CountingWorld().scenario, throwsStateError);
      expect(() => attach('x'), throwsStateError);
      expect(() => log('x'), throwsStateError);
    });
  });

  group('attachments', () {
    test('support strings, bytes, logs and links from helpers', () async {
      void helper() => attach('from a helper');
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given attachments\n',
        [
          Given('attachments', (World w) async {
            helper();
            await Future<void>.delayed(Duration.zero);
            w.attach([1, 2, 3], fileName: 'bytes.bin');
            log('a log line');
            link('https://cucumber.io', title: 'Cucumber');
            w.scenario.attach('{}', mediaType: 'application/json');
          }),
        ],
      );
      expect(
        run.attachments.map(
          (a) => (a.body, a.contentEncoding.value, a.mediaType, a.fileName),
        ),
        [
          ('from a helper', 'IDENTITY', 'text/plain', null),
          ('AQID', 'BASE64', 'application/octet-stream', 'bytes.bin'),
          ('a log line', 'IDENTITY', 'text/x.cucumber.log+plain', null),
          ('https://cucumber.io', 'IDENTITY', 'text/uri-list', 'Cucumber'),
          ('{}', 'IDENTITY', 'application/json', null),
        ],
      );
      expect(run.attachments.every((a) => a.timestamp != null), isTrue);
      final started = run.envelopes
          .map((e) => e.testStepStarted)
          .nonNulls
          .single;
      for (final attachment in run.attachments) {
        expect(attachment.testCaseStartedId, started.testCaseStartedId);
        expect(attachment.testStepId, started.testStepId);
      }
    });

    test('reject unsupported data', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given a bad attachment\n',
        [Given('a bad attachment', () => attach(42))],
      );
      expect(run.result.testCases.single.steps.single.error, isArgumentError);
    });
  });

  group('parameter types', () {
    test('a nullable step cannot weaken a transformer result type', () async {
      const feature = 'Feature: f\n Scenario: s\n  Given a\n';
      var called = false;
      final step = Given('{x}', (int? n) => called = true);
      final invalid = await runFeature(feature, [
        ParameterType<int>('x', 'a', (String s) async => null),
        step,
      ]);
      expect(called, isFalse);
      expect(
        invalid.result.testCases.single.decisiveStep!.error,
        isA<TransformerResultException>(),
      );
      final valid = await runFeature(feature, [
        ParameterType<int?>.single('x', 'a', (s) => int.tryParse(s)),
        step,
      ]);
      expect(valid.result.success, isTrue);
      expect(called, isTrue);
    });

    test('transformers can use the World and be async', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given "Ada" logs in\n',
        [
          ParameterType<User>('user', r'"([^"]*)"', (
            CountingWorld w,
            String name,
          ) async {
            await Future<void>.delayed(Duration.zero);
            w.value = 42;
            return User(name);
          }),
          Given('{user} logs in', (CountingWorld w, User user) {
            if (user.name != 'Ada' || w.value != 42) throw StateError('wrong');
          }),
        ],
        world: CountingWorld.new,
      );
      expect(run.result.success, isTrue);
    });

    test('a transformer returning the wrong type fails the step', () async {
      final run = await runFeature(
        'Feature: f\n  Scenario: s\n    Given Ada logs in\n',
        [
          ParameterType<User>('user', 'Ada', (String s) => s as Object),
          Given('{user} logs in', (User user) {}),
        ],
      );
      expect(
        run.result.testCases.single.steps.single.error,
        isA<TransformerResultException>(),
      );
    });

    test('built-in types are not nullable', () async {
      Object? received;
      await runFeature(
        'Feature: f\n  Scenario: s\n    Given 1.5 and -2 and "x" and word\n',
        [
          Given('{float} and {int} and {string} and {word}', (
            double f,
            int i,
            String s,
            String w,
          ) {
            received = [f, i, s, w];
          }),
        ],
      );
      expect(received, [1.5, -2, 'x', 'word']);
    });
  });

  test('a step with an unexpected multiline argument fails', () async {
    final run = await runFeature(
      'Feature: f\n  Scenario: s\n    Given a step\n      | a |\n',
      [Given('a step', () {})],
    );
    expect(
      run.result.testCases.single.steps.single.error,
      isA<StepArityException>(),
    );
  });

  test('a failing BeforeAll hook stops every test case', () async {
    var ran = false;
    final run =
        await runFeature('Feature: f\n  Scenario: s\n    Given a step\n', [
          BeforeAll(() => throw StateError('setup failed')),
          Given('a step', () => ran = true),
          AfterAll(() {}),
        ]);
    expect(ran, isFalse);
    expect(run.result.success, isFalse);
    expect(run.result.hooks.map((h) => h.status), [
      Status.failed,
      Status.passed,
    ]);
    expect(run.envelopes.where((e) => e.testCase != null), isEmpty);
  });

  test('undefined steps produce Dart snippets', () async {
    final run = await runFeature(
      '''
Feature: f
  Scenario: s
    When I eat 3 "red" apples
      """
      text
      """
''',
      [],
      world: CountingWorld.new,
    );
    final testCase = run.result.testCases.single;
    expect(testCase.status, Status.undefined);
    expect(
      testCase.snippets.single,
      '''
When('I eat {int} {string} apples', (CountingWorld world, int int1, String string1, DocString docString) {
  // Write code here that turns the phrase above into concrete actions
  throw PendingException();
}),
// Or use one of these expressions:
// When('I eat {float} {string} apples', (CountingWorld world, double float1, String string1, DocString docString) {''',
    );
    final suggestions = run.envelopes.map((e) => e.suggestion).nonNulls;
    expect(suggestions, hasLength(1));
    final suggestion = suggestions.single;
    expect(suggestion.pickleStepId, testCase.pickle.steps.single.id);
    expect(suggestion.snippets.map((s) => s.language), ['dart', 'dart']);
    expect(
      formatSnippets([for (final s in suggestion.snippets) s.code]),
      testCase.snippets.single,
      reason: 'the suggestion presents as the snippet shown to users',
    );
    expect(formatSnippets(const []), isEmpty);
  });
}
