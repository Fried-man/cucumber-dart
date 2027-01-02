## 0.0.1 (unreleased)

- **Breaking:** `merge` is now provided by `CucumberOptionsMerge`. Include
  that extension in selective imports and use a statically typed receiver.
  Widened options accept shared settings and reject incompatible factories.
- Summaries use the engine's World error media type for empty scenarios.
  Regenerate older reports to distinguish step-less setup errors from user
  stack traces with identical text.
- `declareCucumberSuite<W>` takes `CucumberOptions<W>` for static World
  checking. Use `options.withWorld(factory)` to bind a new World type.
- Pass `Plugin` instances in `observers:` and report strings in `plugins:`.
  Profiles and environment settings only replace the strings.
- Use `formatSummaryOf(envelopes)` instead of `formatSummary(query)`. The query alone loses
  parse errors and step-less failure details. Summaries now report setup, interruption and run errors.
- `CucumberOptions<W>` carries the inferred World type through `merge` to Dart and Flutter suites.
  Pass overrides inline or type separately stored overrides with the same World. Use
  `CucumberOptions<Never>` for settings shared across unrelated World types.
- Initial version: the `dart test` host of Cucumber for Dart.
  - `cucumber()`, `CucumberOptions` and `CucumberSuite`: declare Gherkin features as `package:test` tests, with
    groups per feature, rule, outline and examples, test locations at the `.feature` lines, and Gherkin tags as
    `package:test` tags.
  - Feature discovery (directories, globs, `path:line`) and configuration from code, `cucumber.yaml` profiles and
    `CUCUMBER_*` environment variables.
  - Reports: `message:` (NDJSON), `html:` and `summary`, merged across the test files of a run.
  - `dart run cucumber:merge` to merge the report parts of CI shards.
  - `attachFile()` attaches a file, with its media type from the file's extension.
  - `package:cucumber/hosting.dart` (`declareCucumberSuite`) for hosts built on the `dart test` host, such as
    `cucumber_flutter`. Under `flutter test`, the reports of the test files of a run are merged without
    `CUCUMBER_RUN_ID`.
  - Re-exports the glue API of `cucumber_core`.
