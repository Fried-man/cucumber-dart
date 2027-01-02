// Exercise the public Dart API from a package outside cucumber_core.
import 'package:cucumber_core/engine.dart';
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:test/test.dart';

final class _Clock extends CucumberPlatform {
  @override
  DateTime now() => DateTime.utc(2026);
}

final class _Ids implements IdScheme {
  var _next = 0;

  @override
  String newId() => 'run-${_next++}';

  @override
  String forGlue(int index, String key) => 'glue-$index';

  @override
  String Function() forSource(String uri) =>
      () => '$uri-${_next++}';
}

final class _Reporter implements Plugin {
  final events = <messages.Envelope>[];
  var closed = false;

  @override
  Future<void> onMessage(messages.Envelope envelope) async {
    expect(closed, isFalse);
    events.add(envelope);
  }

  @override
  void close() => closed = true;
}

void main() {
  test('a host supplies IDs, platform facts and a Messages observer', () async {
    final reporter = _Reporter();
    final platform = _Clock();
    final plan = SuitePlan.create(
      features: const [
        FeatureSource(
          uri: 'f.feature',
          data: 'Feature: f\n  Scenario: s\n    Given x',
        ),
      ],
      glue: [Given('x', () {})],
      plugins: [reporter],
      ids: _Ids(),
      platform: platform,
    );
    final result = await const SerialHost().run(plan);
    expect(result.success, isTrue);
    expect(reporter.closed, isTrue);
    final events = reporter.events;
    expect(events.map((e) => e.pickle?.id), contains(startsWith('f.feature-')));
    expect(events.map((e) => e.stepDefinition?.id), contains('glue-0'));
    final start = events
        .singleWhere((e) => e.testRunStarted != null)
        .testRunStarted!;
    expect(start.id, startsWith('run-'));
    expect(
      start.timestamp.seconds,
      messages.dateTimeToTimestamp(platform.now()).seconds,
    );
    expect(events.last.testRunFinished!.testRunStartedId, start.id);
  });

  test('an optional RegExp capture accounts for the World argument', () async {
    Future<StepResult> run(Function body) async {
      final plan = SuitePlan.create(
        features: const [
          FeatureSource(
            uri: 'f.feature',
            data: 'Feature: f\n  Scenario: s\n    Given y',
          ),
        ],
        glue: [Given(RegExp(r'^(x+)?y$'), body)],
      );
      final result = await const SerialHost().run(plan);
      return result.testCases.single.steps.single;
    }

    final failed = await run((World w, String text) {});
    expect(failed.error, isA<ConversionException>());
    expect(failed.error.toString(), contains('step parameter 2 nullable'));
    final passed = await run((World w, String? text) => expect(text, isNull));
    expect(passed.status, Status.passed);
  });

  test('an unmatched capture needs a nullable transformer parameter', () async {
    Future<StepResult> run(ParameterType<String> type) async {
      final plan = SuitePlan.create(
        features: const [
          FeatureSource(
            uri: 'f.feature',
            data: 'Feature: f\n  Scenario: s\n    Given 2',
          ),
        ],
        glue: [
          type,
          Given('{digit}', (String value) => expect(value, 'absent')),
        ],
      );
      final result = await const SerialHost().run(plan);
      return result.testCases.single.steps.single;
    }

    final failed = await run(ParameterType.single('digit', r'(1)?2', (s) => s));
    expect(failed.error, isA<ConversionException>());
    expect(failed.error.toString(), contains('Capture group 1 of {digit}'));
    expect(failed.error.toString(), contains('String?'));
    final passed = await run(
      ParameterType('digit', r'(1)?2', (String? s) => s ?? 'absent'),
    );
    expect(passed.status, Status.passed);
  });

  test('a reporter can inspect glue and format undefined steps', () async {
    final steps = <messages.StepDefinition>[];
    final hooks = <messages.Hook>[];
    final suggestions = <String>[];
    final plan = SuitePlan.create(
      features: const [
        FeatureSource(
          uri: 'a.feature',
          data: 'Feature: f\n  Scenario: s\n    Then missing',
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
      features: [
        FeatureSource(uri: uri, data: 'Feature: f\n  Scenario: s\n    Given x'),
      ],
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
