## 0.0.1 (unreleased)

- Honor `abortPickle` during startup and between attempts. An interruption
  before the first attempt returns a not-run result and fails the run.
  Synchronous observer cancellation preserves event order for other plugins.
- `World.scenario` and `World.parameters` throw `StateError` in callbacks
  bound to an expired attempt. Save values for later use during the attempt.
- Reserve `text/x.cucumber.world-error+plain` for World factory failures.
- Engine-produced `TestCaseResult.steps` lists are read-only. Copy the list
  before editing it for display.
- Isolate message collections per observer and make executable pickles
  read-only, including their tags and table contents.
- **Breaking:** call `expected.diff(actual)` on the expected `DataTable`.
  Swap previously reversed operands to preserve the signs in failure reports.
- **Breaking:** use `FeatureSource(uri: ..., data: ...)`. Obtain plan nodes
  from `SuitePlan`. Extend `CucumberPlatform` with a `base`, `final` or
  `sealed` subclass instead of implementing it.
- Reject asynchronous World factories, duplicate feature URIs per plan and
  unsupported parameter pattern flags. Snapshot parameter pattern lists.
- `SuitePlan.start()` rejects a closing or closed plan. Repeated lifecycle
  calls from synchronous observers share the in-flight future.
- Reject duplicate registration of the same plugin instance within a plan.
- Initial version: the runner-agnostic engine of Cucumber for Dart.
  - Typed hook constructors: `Before.scenario`, `After.scenario`, `BeforeStep.step`, `AfterStep.step`,
    `BeforeAll.run` and `AfterAll.run` infer the context without a parameter annotation.
  - Glue API: steps with Cucumber Expressions or regular expressions, scenario, step and test-run hooks, parameter
    types, typed data tables and doc strings, a typed World, attachments, `pending()` and `skipScenario()`.
  - Engine: `SuitePlan` (parsing, glue loading with arity and type checks, filtering by tags, names and lines,
    ordering) and `SerialHost`; retries, dry run, snippets and Cucumber Messages 35.
  - `SuitePlan.create(afterUserCode:)` lets hosts fail a step or hook for errors their framework catches outside
    the user code's zone (used by `cucumber_flutter` for exceptions reported during widget tests).
  - Passes 47 of the 49 Cucumber Compatibility Kit 31.0.0 samples.

### Migrating from earlier Git revisions

- `IdScheme.forSource(uri)` now returns a `String Function()` suitable for `GherkinOptions`.
  Use `IdScheme.incrementing().newId` or `IdScheme.deterministic().newId` instead of standalone generators.
- Use `SerialHost.run(plan)` for direct execution. Framework integrations declare the plan's
  nodes themselves; the `TestHost` interface and `SerialHost.declare` have been removed.
- Use `PickleOrder.defined` and `PickleOrder.reverse` in place of `DefinedOrder()` and `ReverseOrder()`.
- Replace `skip()` with `skipScenario()` and `Status.isFailedish` with `Status.isFailure`.
- Give step expressions a static type of `String`, `RegExp` or `Pattern`. Use `String?` for optional
  capture groups in custom transformers.
- Use `RunOptions` for selection and `Plugin` for messages. `PickleFilter`, `MessageBus`,
  `SupportCodeLibrary` and `SuitePlan.library` are internal. Read `stepDefinition` and `hook` envelopes
  to inspect registered glue.
- Replace `SnippetGenerator.keyword` and `SnippetGenerator.present` with `snippetKeyword` and
  `formatSnippets`. The engine generates snippets in `suggestion` messages.
- Pass nodes from the current plan to `runPickle`. Foreign nodes now throw `ArgumentError`.
