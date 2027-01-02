# Public API review

This inventory covers the five public libraries. Each row lists the names
introduced there; re-exports carry the same contract. The review covers
the pre-release API and does not declare a 1.0 freeze.

See the [current freeze assessment](freeze-assessment.md) for the recommendation,
consumer trials and release criteria. The [previous review](freeze-review.md)
and [earlier assessment](api-readiness.md) describe earlier revisions.

## Decisions for the pilot

All five libraries are supported public contracts, including the two host
libraries. The smaller audience for `engine.dart` and `hosting.dart` still
needs source compatibility. Use the same breaking-change policy for each
library and its re-exports. There are no experimental public libraries.

- Keep World factories synchronous. Use `Before` for asynchronous setup.
  Explicitly typed async factories fail declaration; a Future returned
  through a wider type fails the attempt. `merge` retains the receiver's
  World type. Use `withWorld` to introduce a different type.
- Name both `FeatureSource(uri: ..., data: ...)` arguments. Hosts must
  supply one source per URI in a plan. The engine constructs all nodes;
  consumers traverse the sealed tree and execute its original nodes.
  Use Messages and `GherkinIndex` for synthetic source tooling.
- Support `implements` for `Plugin`, `IdScheme`, `Scenario`, `Step` and
  `TestRun`, including consumer test doubles. Add capabilities through
  extensions or separate interfaces when possible. Preserve `World` and
  `FlutterWorld` subclass and mixin use. `CucumberPlatform` is a base
  class so hosts inherit new defaults; use a final or base subclass.
- Keep `PendingException` and `SkippedException` open. Implementations and
  subclasses carry their message or reason into the same control flow.
- Preserve the native declaration callback, including named parameters.
  Introduce a separate callback if future host capabilities require new
  arguments. Preserve explicit `resetForRetry` in widget suites.
- `abortPickle` fails the run and prevents new attempts for that invocation.
  An interruption before the first attempt returns a not-run result. Events
  already sent remain final, including retry intent. Observers receive nested
  events after the triggering event. World and tester getters require a live
  attempt, even in retained zone callbacks.
- A non-passing `BeforeStep` suppresses subsequent guards and the body.
  `AfterStep` sees the guard outcome. Emit one combined step result.
  This intentionally includes skip and pending; callers can rely on a
  guard to prevent side effects.
- Treat new cases of sealed families and enums as breaking. Preserve
  declaration order where it affects status severity and hook execution.
  Review defaults, error types, argument ordering, message relationships
  and observer lifecycle alongside source compatibility.

## Checking API changes

From the repository root, run `dart pub get --enforce-lockfile`, then
`flutter pub get` in `packages/cucumber_flutter`. Back at the root, run:

```sh
dart run tool/public_api.dart
dart test tool/public_api_test.dart
```

The Flutter workflow checks both workspaces together. The [baseline](public-api.json)
has a sorted namespace per library and one signature list per declaration.
The inventory is 88 declarations: 39 in core glue, 30 more in the
engine, 12 in the Dart suite library, 3 in hosting and 4 in Flutter. The
library namespaces have 39, 69, 51, 3 and 53 names respectively after
re-exports and exclusions.

The generator uses the pinned Dart analyzer to resolve exports, callbacks,
generics, nullability, defaults, modifiers, enum order, constants, constructors
and public members. It records inherited contracts through superclass,
interface and mixin references to their declarations. It ignores private and
`@internal` members. Consumer tests check extension and import boundaries
including invalid code. The snapshot does not compare method bodies, the
internals of dependency types, or runtime behavior. Keep running the host,
engine, widget and compatibility tests.

For intentional changes run `dart run tool/public_api.dart --update`, then
review `git diff -- docs/public-api.json` and rerun both checks. Inspect every
affected re-export. Record migration instructions in the owning package's
changelog and apply Dart's versioning rules. A changed snapshot requests
review even for an additive change; regeneration alone doesn't establish
compatibility. Keep the baseline in the same commit as the API change.

## `package:cucumber_core/cucumber_core.dart`

| Exports | Decision and compatibility concerns |
| --- | --- |
| `Glue`, `StepGlue`, `Given`, `When`, `Then` | Keep the sealed vocabulary and explicit lists. Preserve expression and RegExp support. Variable arity is checked at suite load, with 12 positional arguments including World and multiline input. |
| `HookGlue`, `HookKind`, `Before`, `After`, `BeforeStep`, `AfterStep`, `BeforeAll`, `AfterAll` | Keep the typed constructors and ordering rules. Adding kinds can break exhaustive switches. |
| `ParameterType`, `DataTableType`, `DocStringType`, `DataTable`, `DocString` | Keep the typed conversion boundary. `@internal` witnesses, specs and converter constructors are excluded. |
| `World`, `DefaultWorld`, `Scenario`, `Step`, `TestRun` | Preserve World mixin and subclass use. Treat new required interface members as breaking. Context is scoped to an attempt or run. |
| `attach`, `link`, `log`, `SourceReference`, `Status` | Keep synchronous context helpers, source locations and status ordering. Review enum additions as breaking. |
| `GlueError`, `GlueException`, `ConversionException`, `TableDiffException`, `PendingException`, `SkippedException`, `pending`, `skipScenario` | Preserve catchable types and control flow. Message prose is for people. |
| `Plugin`, `CallbackPlugin`, `CollectingPlugin` | Keep the two-method interface. Specify ownership, ordering and errors, including teardown. |

## `package:cucumber/cucumber.dart`

Re-exports the core library above.

| Exports | Decision and compatibility concerns |
| --- | --- |
| `cucumber`, `CucumberSuite`, `CucumberOptions`, `CucumberOptionsMerge`, `CucumberConfigurationException` | Keep World inference, typed settings composition, immutable option snapshots and native test declaration. Separate configurable strings from code-only observers. |
| `attachFile` | Keep file access in the IO host. |
| `HtmlPlugin`, `NdjsonPlugin`, `SummaryPlugin` | Preserve single-suite instances. Automatic merging belongs to configured file destinations. |
| `ReportPart`, `mergeReportParts`, `formatSummaryOf` | Use Messages envelopes as the interchange format. Query loses setup diagnostics; retain no Query overload. Count final attempts separately from run success. Do not parse console text for automation. |

## `package:cucumber_core/engine.dart`

Re-exports `cucumber_core.dart`. This is the extension surface for hosts
independent of `package:test`.

| Exports | Decision and compatibility concerns |
| --- | --- |
| `SuitePlan`, `SerialHost`, `RunOptions` | Keep the synchronous plan factory and asynchronous single-run lifecycle. Snapshot resolved values at creation; leave environment and file precedence to hosts. |
| `PlanNode`, `PlanGroup`, `FeatureNode`, `RuleNode`, `OutlineNode`, `ExamplesNode`, `PickleNode`, `ParseErrorNode` | Preserve tree traversal and selected node identity. Adding sealed variants requires a breaking-change review. |
| `FeatureSource`, `LoadedFeature`, `SourceLoader`, `GherkinIndex`, `ScenarioLocation`, `ExampleRowLocation` | Keep for source tooling and navigation from nodes to Messages. Treat a change of Messages major version as a public compatibility review. |
| `PickleOrder`, `RandomOrder`, `IdScheme`, `CucumberPlatform` | Keep reproducible ordering, injectable IDs and platform facts. Preserve external implementations of ID schemes and platform subclasses. |
| `StepResult`, `TestCaseResult`, `TestRunResult` | Keep separate attempt, hook and run outcomes. The awaited run result includes shutdown errors. |
| `formatSnippets`, `snippetKeyword`, `copyWorldParameters` | Keep shared host utilities so reporters and hosts agree on generated glue and parameter copying. |
| `cucumberCoreVersion`, `implementationName`, `protocolVersion` | Keep metadata names stable; values change with releases. |

## `package:cucumber/hosting.dart`

| Exports | Decision and compatibility concerns |
| --- | --- |
| `declareCucumberSuite` | Keep one declaration path for native hosts. Carry the options' World type into the factory and specify retry and failure callbacks. |
| `ScenarioTestDeclarer`, `declarePackageTest` | Preserve the callback shape, source location, tags and timeout. New named parameters can break existing callbacks. Keep the native default available for delegation. |

## `package:cucumber_flutter/cucumber_flutter.dart`

Re-exports `cucumber.dart` except `cucumber` and `CucumberSuite`.

| Exports | Decision and compatibility concerns |
| --- | --- |
| `cucumberWidgets`, `CucumberWidgetSuite` | Mirror Dart suite settings. Keep `testWidgets` execution and explicit reset before retries. |
| `FlutterWorld`, `DefaultFlutterWorld` | Preserve access to the active tester only inside the widget test. |

For changes, review the `show` and `hide` lists together with constructor
parameters, type bounds, members, typedefs and inherited contracts. Exercise
the consumer tests and both guides from outside the defining library.
Imports under `src/` and `@internal` members are implementation details.
