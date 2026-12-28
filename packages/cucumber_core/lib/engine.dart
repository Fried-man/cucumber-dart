/// The Cucumber engine API for hosts: plan a suite, declare it in a test
/// framework, run it and collect its messages.
///
/// ```dart
/// import 'package:cucumber_core/engine.dart';
///
/// Future<void> main() async {
///   final messages = CollectingPlugin();
///   final plan = SuitePlan.create(
///     features: [
///       const FeatureSource('features/belly.feature', '''
/// Feature: Belly
///   Scenario: a few cukes
///     Given I have 42 cukes in my belly
/// '''),
///     ],
///     glue: [Given('I have {int} cukes in my belly', (int cukes) {})],
///     plugins: [messages],
///   );
///   final result = await const SerialHost().run(plan);
///   print('${result.success}: ${messages.envelopes.length} messages');
/// }
/// ```
///
/// - [SuitePlan.create] parses [FeatureSource]s, loads the glue, and filters
///   and orders ([PickleOrder]) the pickles into a tree of
///   [PlanNode]s, configured by [RunOptions].
/// - A [TestHost] declares that tree in a test framework and runs each
///   [PickleNode] with the plan. [SerialHost] runs a plan directly and
///   returns its [TestRunResult].
/// - [CucumberPlatform] supplies the clock and the `meta` facts, and
///   [IdScheme] allocates message IDs.
///
/// To inspect registered definitions and hooks, pass a [Plugin] and read
/// the `stepDefinition` and `hook` envelopes delivered when the plan starts.
/// Import `package:cucumber_messages/cucumber_messages.dart` with a prefix
/// to name the protocol types alongside the glue types.
///
/// This library includes the glue API of `package:cucumber_core/cucumber_core.dart`.
library;

export 'cucumber_core.dart';
export 'src/filter/pickle_order.dart'
    show DefinedOrder, PickleOrder, RandomOrder, ReverseOrder;
export 'src/gherkin/gherkin_index.dart'
    show ExampleRowLocation, GherkinIndex, ScenarioLocation;
export 'src/gherkin/source_loader.dart'
    show FeatureSource, LoadedFeature, SourceLoader;
export 'src/plan/plan_nodes.dart'
    show
        ExamplesNode,
        FeatureNode,
        OutlineNode,
        ParseErrorNode,
        PickleNode,
        PlanGroup,
        PlanNode,
        RuleNode;
export 'src/plan/suite_plan.dart'
    show RunOptions, SerialHost, SuitePlan, TestHost;
export 'src/runtime/ids.dart'
    show IdGenerator, IdScheme, IncrementingIdGenerator, UuidIdGenerator;
export 'src/runtime/platform.dart' show CucumberPlatform;
export 'src/runtime/results.dart'
    show StepResult, TestCaseResult, TestRunResult;
export 'src/runtime/snippets.dart' show formatSnippets, snippetKeyword;
export 'src/version.dart'
    show cucumberCoreVersion, implementationName, protocolVersion;
export 'src/world/parameters.dart' show copyWorldParameters;
