// Exercise the public Dart API from a package outside cucumber_core.
import 'package:cucumber_core/engine.dart';
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:test/test.dart';

void main() {
  test('a reporter can inspect glue and format undefined steps', () async {
    final steps = <messages.StepDefinition>[];
    final hooks = <messages.Hook>[];
    final suggestions = <String>[];
    final plan = SuitePlan.create(
      features: const [
        FeatureSource(
          'a.feature',
          'Feature: f\n  Scenario: s\n    Then missing',
        ),
      ],
      glue: [Before(() {}), Given('known', () {})],
      plugins: [
        CallbackPlugin((event) {
          if (event.stepDefinition case final step?) steps.add(step);
          if (event.hook case final hook?) hooks.add(hook);
          if (event.suggestion case final suggestion?) {
            suggestions.add(
              formatSnippets([
                for (final snippet in suggestion.snippets) snippet.code,
              ]),
            );
          }
        }),
      ],
    );
    final result = await const SerialHost().run(plan);
    expect(steps.single.pattern.source, 'known');
    expect(hooks, hasLength(1));
    expect(result.testCases.single.status, Status.undefined);
    expect(suggestions.single, startsWith("Then('missing'"));
  });

  test('a host can only run scenarios selected by its own plan', () async {
    final events = <messages.Envelope>[];
    var runs = 0;
    SuitePlan create(String uri) => SuitePlan.create(
      features: [FeatureSource(uri, 'Feature: f\n  Scenario: s\n    Given x')],
      glue: [Given('x', () => runs++)],
      plugins: [CallbackPlugin(events.add)],
    );

    final plan = create('a.feature');
    for (final uri in ['a.feature', 'b.feature']) {
      final other = create(uri);
      await expectLater(
        plan.runPickle(other.pickles.single),
        throwsArgumentError,
      );
      await other.finish();
    }
    expect(plan.isStarted, isFalse);
    expect(events, isEmpty);
    expect(runs, 0);

    final feature = plan.children.single as FeatureNode;
    final node = feature.children.single as PickleNode;
    final TestCaseResult result = await plan.runPickle(node);
    final TestRunResult run = await plan.finish();
    expect(run.success, isTrue);
    expect(run.testCases.single, same(result));
    expect(runs, 1);
    expect(
      events.map((e) => e.testCase?.pickleId).whereType<String>().single,
      events.map((e) => e.pickle?.id).whereType<String>().single,
    );
  });
}
