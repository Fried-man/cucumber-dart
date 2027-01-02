import 'dart:async';

import 'package:cucumber_core/engine.dart';
import 'package:test/test.dart';

const _source = FeatureSource(
  uri: 'x.feature',
  data: 'Feature: A\n Scenario: B\n  Given red\n  Then blue\n',
);

void main() {
  test('late completion after abort does not invoke host checks', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    var checks = 0;
    final plan = SuitePlan.create(
      features: [_source],
      glue: [
        Given('red', () {
          entered.complete();
          return release.future;
        }),
        Then('blue', () {}),
      ],
      afterUserCode: () => checks++,
    );
    final node = plan.pickles.single;
    final pending = plan.runPickle(node);
    await entered.future;
    plan.abortPickle(node);
    expect((await pending).status, Status.failed);
    expect((await plan.finish()).success, isFalse);
    release.complete();
    await Future<void>.delayed(Duration.zero);
    expect(checks, 0);
  });

  test(
    'aborting in a failing factory leaves the finished case closed',
    () async {
      late SuitePlan plan;
      final messages = CollectingPlugin();
      plan = SuitePlan.create(
        features: [_source],
        glue: [],
        plugins: [messages],
        world: () {
          plan.abortPickle(plan.pickles.single);
          throw StateError('interrupted');
        },
      );
      final result = await const SerialHost().run(plan);
      expect(result.success, isFalse);
      expect(messages.envelopes.where((e) => e.attachment != null), isEmpty);
    },
  );

  test('a multiline converter can interrupt before the step body', () async {
    late SuitePlan plan;
    var called = false;
    plan = SuitePlan.create(
      features: [
        const FeatureSource(
          uri: 'doc.feature',
          data:
              'Feature: A\n Scenario: B\n  Given red\n   """\n   42\n   """\n',
        ),
      ],
      glue: [
        DocStringType<int>((text) {
          plan.abortPickle(plan.pickles.single);
          return int.parse(text);
        }),
        Given('red', (int value) => called = true),
      ],
    );
    final result = await const SerialHost().run(plan);
    expect(result.error, isA<StateError>());
    expect(called, isFalse);
  });

  test(
    'abort during automatic startup allows a later deliberate replay',
    () async {
      var calls = 0;
      final plan = SuitePlan.create(
        features: [_source],
        glue: [Given('red', () => calls++), Then('blue', () => calls++)],
      );
      final node = plan.pickles.single;
      final pending = plan.runPickle(node);
      plan.abortPickle(node);
      final cancelled = await pending;
      expect(cancelled.ran, isFalse);
      expect(cancelled.attempts, 0);
      expect(calls, 0);
      expect((await plan.runPickle(node)).status, Status.passed);
      expect(calls, 2);
      final result = await plan.finish();
      expect(result.success, isFalse);
      expect(result.testCases, hasLength(1));
    },
  );

  for (final phase in [
    'testCase',
    'testCaseStarted',
    'testStepStarted',
    'testStepFinished',
    'testCaseFinished',
  ]) {
    test('abort on $phase preserves event order for every observer', () async {
      final first = CollectingPlugin();
      final last = CollectingPlugin();
      final delayed = CollectingPlugin();
      late SuitePlan plan;
      var worlds = 0;
      var calls = 0;
      var cancelled = false;
      final retry = phase == 'testCaseFinished';
      plan = SuitePlan.create(
        features: [_source],
        world: () => ++worlds,
        options: const RunOptions(retry: 1),
        glue: [
          Given('red', () {
            calls++;
            if (retry) throw StateError('retry');
          }),
          Then('blue', () => calls++),
        ],
        plugins: [
          first,
          CallbackPlugin((message) {
            if (!cancelled && message.toJson().containsKey(phase)) {
              cancelled = true;
              plan.abortPickle(plan.pickles.single);
            }
          }),
          last,
          CallbackPlugin((message) async {
            await Future<void>.value();
            delayed.onMessage(message);
          }),
        ],
      );
      await plan.start();
      final result = await plan.runPickle(plan.pickles.single);
      final run = await plan.finish();
      expect(run.success, isFalse);
      expect(run.pluginErrors, isEmpty);
      final started = phase != 'testCase';
      expect(result.attempts, started ? 1 : 0);
      expect(result.status, started ? Status.failed : Status.skipped);
      expect(run.testCases, started ? [result] : isEmpty);
      expect(worlds, !started || phase == 'testCaseStarted' ? 0 : 1);
      expect(calls, retry || phase == 'testStepFinished' ? 1 : 0);
      final events = first.envelopes;
      for (final other in [last, delayed]) {
        expect(
          other.envelopes.map((e) => e.toJson()),
          events.map((e) => e.toJson()),
        );
      }
      expect(
        events
            .expand((e) => e.toJson().keys)
            .where((k) => k.startsWith('test')),
        [
          'testRunStarted',
          'testCase',
          if (started) ...[
            'testCaseStarted',
            if (phase != 'testCaseStarted') ...[
              'testStepStarted',
              'testStepFinished',
            ],
            if (retry) ...['testStepStarted', 'testStepFinished'],
            'testCaseFinished',
          ],
          'testRunFinished',
        ],
      );
      expect(
        events.map((e) => e.testStepFinished?.testStepId).nonNulls,
        events.map((e) => e.testStepStarted?.testStepId).nonNulls,
      );
      expect(
        events.map((e) => e.testCaseFinished?.testCaseStartedId).nonNulls,
        events.map((e) => e.testCaseStarted?.id).nonNulls,
      );
    });
  }
}
