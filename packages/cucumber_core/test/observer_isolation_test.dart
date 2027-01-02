import 'package:cucumber_core/engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'plan readers and observers cannot change execution or reports',
    () async {
      for (final first in [true, false]) {
        final collector = CollectingPlugin();
        final editor = CallbackPlugin((e) async {
          if (!first) await Future<void>.value();
          e.gherkinDocument?.feature?.children.clear();
          e.pickle?.tags.clear();
          e.pickle?.steps.single.argument!.dataTable!.rows.single.cells.clear();
          e.pickle?.steps.clear();
          e.testCase?.testSteps.last.stepDefinitionIds!.clear();
          e.testCase?.testSteps.clear();
        });
        final calls = <String>[];
        final plan = SuitePlan.create(
          features: [
            const FeatureSource(
              uri: 'a.feature',
              data:
                  'Feature: F\n @run\n Scenario: S\n  Given fail\n   | value |',
            ),
          ],
          glue: [
            Before(() => calls.add('before'), tags: '@run'),
            Given('fail', (DataTable table) {
              calls.add(table.cell(0, 0));
              throw StateError('boom');
            }),
          ],
          options: const RunOptions(retry: 1),
          plugins: first ? [editor, collector] : [collector, editor],
        );
        final pickle = plan.pickles.single.pickle;
        final step = pickle.steps.single;
        final rows = step.argument!.dataTable!.rows;
        for (final list in <List<Object?>>[
          pickle.steps,
          pickle.tags,
          pickle.astNodeIds,
          step.astNodeIds,
          rows,
          rows.single.cells,
        ]) {
          expect(list.clear, throwsUnsupportedError);
        }
        plan.features.single.document!.feature!.children.clear();
        final result = await const SerialHost().run(plan);
        expect(result.pluginErrors, isEmpty);
        expect(result.success, isFalse);
        expect(result.testCases.single.status, Status.failed);
        expect(calls, ['before', 'value', 'before', 'value']);
        final events = collector.envelopes;
        expect(
          events.map((e) => e.pickle).nonNulls.single.toJson(),
          pickle.toJson(),
        );
        expect(
          events
              .map((e) => e.gherkinDocument)
              .nonNulls
              .single
              .feature!
              .children,
          hasLength(1),
        );
        final steps = events.map((e) => e.testCase).nonNulls.single.testSteps;
        expect(steps, hasLength(2));
        expect(steps.last.stepDefinitionIds, hasLength(1));
      }
    },
  );
}
