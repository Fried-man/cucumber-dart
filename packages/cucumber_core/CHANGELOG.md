## 0.0.1 (unreleased)

- Initial version: the runner-agnostic engine of Cucumber for Dart.
  - Glue API: steps with Cucumber Expressions or regular expressions, scenario, step and test-run hooks, parameter
    types, typed data tables and doc strings, a typed World, attachments, `pending()` and `skipScenario()`.
  - Engine: `SuitePlan` (parsing, glue loading with arity and type checks, filtering by tags, names and lines,
    ordering) and `SerialHost`; retries, dry run, snippets and Cucumber Messages 35.
  - `SuitePlan.create(afterUserCode:)` lets hosts fail a step or hook for errors their framework catches outside
    the user code's zone (used by `cucumber_flutter` for exceptions reported during widget tests).
  - Passes 47 of the 49 Cucumber Compatibility Kit 31.0.0 samples.

### Migrating from earlier Git revisions

- Replace `skip()` with `skipScenario()` and `Status.isFailedish` with `Status.isFailure`.
- Give step expressions a static type of `String`, `RegExp` or `Pattern`. Use `String?` for optional
  capture groups in custom transformers.
- Use `RunOptions` for selection and `Plugin` for messages. `PickleFilter`, `MessageBus`,
  `SupportCodeLibrary` and `SuitePlan.library` are internal. Read `stepDefinition` and `hook` envelopes
  to inspect registered glue.
- Replace `SnippetGenerator.keyword` and `SnippetGenerator.present` with `snippetKeyword` and
  `formatSnippets`. The engine generates snippets in `suggestion` messages.
- Pass nodes from the current plan to `runPickle`. Foreign nodes now throw `ArgumentError`.
