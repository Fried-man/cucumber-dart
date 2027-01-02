# Cucumber Dart: freeze review

For `d1b6282` see the [current freeze assessment](freeze-assessment.md).

**Follow-up:** The findings below describe the reviewed revision. Subsequent
commits isolate observer data, protect executable pickles and results, align
`expected.diff(actual)` with the guide, support widened settings through
`CucumberOptionsMerge`, reserve a World failure media type, and explain
multiline mismatches at execution. See the [current contracts](public-api.md)
and the [host consumer tests](../packages/cucumber/test/core_consumer_test.dart).
An independent project trial and multi-platform CI remain release criteria.

Reviewed `2d09870` on 2027-01-01. **Keep the authoring model, pilot from Git,
and hold the 1.0 API freeze.** The most urgent problem is that a reporting
plugin can change which steps execute. The most consequential design choices
still open are table comparison direction and how to layer options across
World types. None requires replacing the DSL.

This updates the [historical review](api-readiness.md). Its first four findings
have fixes; its fifth concerns inference when starting with a genuinely
untyped base. The `merge` problem below has a different cause. The current
[inventory and pilot policy](public-api.md) cover all five libraries. A single
package version covers each package's entry points and re-exports.

| Library | New names | Decision |
| --- | ---: | --- |
| `cucumber_core.dart` | 39 | Keep the step, hook, World, outcome and conversion vocabulary. Resolve `diff`, observer isolation and extension rights before committing to behavior. |
| `engine.dart` | 30 | Highest risk. Protect plan and result data, specify repeated execution, and test an independent host. Keep the named `FeatureSource` arguments and engine-owned nodes. |
| `cucumber.dart` | 11 | Keep native declaration, profiles, observers and Messages-based reports. Resolve widened options and summary classification. |
| `hosting.dart` | 3 | Retain the current callback for the pilot. Verify a consumer can implement it outside this workspace, including timeout, interruption and shutdown. |
| `cucumber_flutter.dart` | 4 | Keep `cucumberWidgets`, `FlutterWorld` and explicit retry reset. Shared issues apply through re-exports. The widget-specific surface needs no redesign on this evidence. |

## What the local checks establish

Windows, Dart 3.14.0, Flutter 3.50.0 stable, existing resolved workspaces.
Tests used `--test-randomize-ordering-seed=112` in each package.

| Check | Result |
| --- | --- |
| `dart analyze --fatal-infos` at root and in the Flutter workspace | Both clean |
| `dart test` in core | 256 passed, 2 skipped |
| `dart test` in the Dart host | 419 passed, 3 skipped |
| `flutter test --no-pub` | 25 passed |
| `dart run tool/public_api.dart` | Baseline matches, 5 libraries, 87 declarations |
| `dart test tool/public_api_test.dart` | 3 passed, including positive and negative consumer diagnostics |

The [CCK report](compatibility.md) is credible: 47/49 on **each** of
`SerialHost` and `dart test`. The [pin][pin] and [upstream snapshot][head]
have the same `devkit/samples` Git tree (`d14b7c52c54b58811703e21b4f41a2cc986e5d52`),
including all 49 sample directories. That comparison covers sample contents,
not changes to the comparator. Markdown needs parser support; `test-run-exception`
uses a reference-runner fault switch. Keep fault injection in tests. Neither
skip calls for a new runner option. The comparison normalizes IDs and ignores
some diagnostics, timings and snippet text. Flutter has separate widget tests.

The baseline is a useful source compatibility check. It cannot detect a
changed outcome with identical signatures, mutable nested lists, or changed
behavior in a compatible dependency. This review did not rerun the full CI
matrix, mutation or coverage jobs, upstream test suites or clean installation.

## Public-import probes

These observations come from an analyzer-clean temporary consumer under
`packages/cucumber/test`, using `package:cucumber/cucumber.dart` and
`package:cucumber_core/engine.dart`. Each example uses a fresh plan.

### 1. A reporting plugin can suppress a failing step

```dart
import 'package:cucumber_core/engine.dart';

Future<void> main() async {
  const source = FeatureSource(
    uri: 'a.feature',
    data: 'Feature: A\n Scenario: B\n  Given fail\n',
  );
  for (final edit in [false, true]) {
    var ran = false;
    final plan = SuitePlan.create(
      features: [source],
      glue: [
        Given('fail', () {
          ran = true;
          throw StateError('boom');
        }),
      ],
      plugins: [
        CallbackPlugin((e) {
          if (edit) e.pickle?.steps.clear();
        }),
      ],
    );
    final result = await const SerialHost().run(plan);
    print([ran, result.success, result.testCases.single.status, result.pluginErrors]);
  }
}
```

Observed `[true, false, Status.failed, []]` then
`[false, true, Status.passed, []]`. This requires a consumer mutating the
message. A formatter filtering or sorting lists in place can do so accidentally.
The [source loader](../packages/cucumber_core/lib/src/gherkin/source_loader.dart)
wraps the outer lists. The [bus](../packages/cucumber_core/lib/src/runtime/message_bus.dart)
delivers the same nested objects before the
[assembler](../packages/cucumber_core/lib/src/runtime/test_case_assembler.dart)
reads `pickle.steps` and `pickle.tags`.

**Release criterion:** observers and public plan readers cannot alter execution
or another observer's report. Prefer deeply read-only protocol collections
where feasible; otherwise isolate execution data and observer snapshots.
Keep `Envelope` as the public type. Test two observers in both orders, direct
node access, tags, nested table rows, async delivery and retries. A write may
be rejected or affect a private copy; the throwing step must still run and
fail. Benchmark large suites before choosing a copying strategy. Until fixed,
treat received messages as borrowed and copy collections before editing.

### 2. A host can erase a failure diagnostic

With the same failing step and no plugin, call `final r = await
plan.runPickle(plan.pickles.single)`. `r.decisiveStep` described the failure.
After `r.steps.clear()`, `(await plan.finish()).testCases.single.decisiveStep`
was `null`. The failed status remained. The
[runner](../packages/cucumber_core/lib/src/runtime/test_case_runner.dart)
passes a mutable list into the [result](../packages/cucumber_core/lib/src/runtime/results.dart).
Snapshot it when producing engine results. Preserve the public `const`
constructors if caller-created results intentionally retain their inputs;
document that distinction. Cover skipped, retried and aborted attempts too.

Sequentially awaiting `runPickle` twice on one node also ran it twice and
produced two case results. Concurrent use of that node is explicitly rejected.
Decide whether sequential replay is supported and test report counts and
attempt numbering. This is a contract question, separate from the mutation bug.

### 3. The guide and JVM put the expected table on the opposite side

The [guide](guide/writing-glue.md) and its
[fixture](../packages/cucumber/fixtures/guide/test/steps/shop_steps.dart)
use `expected.diff(actualRows)`. So does [JVM's `diff(DataTable actual)`][table]
in terms of receiver direction, and [Ruby][ruby-table] describes comparing
the feature argument with actual values. Dart's
[implementation](../packages/cucumber_core/lib/src/data/data_table.dart)
and unit tests use `actual.diff(expected)`.

`DataTable([['feature']]).diff([['app']])` produced `- app` and `+ feature`.
The [exception](../packages/cucumber_core/lib/src/data/table_diff.dart)
defines minus as expected-only. A passing example cannot catch this reversal.

**Recommendation:** adopt `expected.diff(actual)` before freeze. Feature
tables naturally arrive as the receiver. Change the comparison order, API
docs, unit tests and the CCK glue that uses the old direction together.
Check exact signs with unequal tables and raw lists. Existing users relying
on the old signs must swap sides. If keeping the current contract, fix the
guide and fixture instead and flag the migration difference.

### 4. Widening typed options can make an ordinary merge throw

```dart
class Shop {}

final CucumberOptions<Object> shared = CucumberOptions<Shop>(world: Shop.new);
final smoke = shared.merge(CucumberOptions(tags: '@smoke'));
```

The analyzer accepts this. Evaluation throws
`type 'CucumberOptions<Object>' is not a subtype of type 'CucumberOptions<Shop>' of 'other'`.
The runtime receiver still has `W = Shop`. Dart allows widening a generic
class but checks the argument to [merge](../packages/cucumber/lib/src/options.dart)
against the original type. This occurs even when the overlay has no factory.
A helper accepting `CucumberOptions<Object>` or a heterogeneous list can
introduce the widening. `withWorld` addresses a different use case.

**Recommendation:** keep typed `merge` for a known World. Teach consumers to
retain the concrete type through composition. If shared profile helpers are
part of the intended stable API, try a World-independent overlay or a
typed `copyWith` for ordinary filters before committing to more overloads.
Test concrete, widened, and heterogeneous callers with and without a factory.
Broadening `merge` alone must not admit an incompatible factory.

### 5. A successful World can produce a failed summary

Use `Given('fail', () {})`, a `CollectingPlugin`, and this factory:

```dart
world: () {
  attach('World creation failed: example',
      mediaType: 'text/x.cucumber.stacktrace+plain');
  return Shop();
},
```

`SerialHost` returned success. `formatSummaryOf(messages.envelopes)` printed
`1 scenario (1 failed)` and `1 step (1 passed)`. This narrow case requires
a setup attachment with that specific media type and prefix, outside a step.
The [summary](../packages/cucumber/lib/src/summary.dart) interprets its body
as engine state. Prefer actual step results when present. For empty scenarios,
define an unambiguous setup diagnostic convention within Messages or restrict
factory attachments explicitly. Test genuine setup failure, an ordinary
attachment, an empty scenario, retry and merged NDJSON replay.

### 6. Dry runs verify matching only

With `Given('fail', (DataTable t) {})` and no table in the feature, a dry
run succeeded with `skipped`. Execution failed with a World type diagnostic.
The declaration has a possible table layout; the actual step lacks the table.
This fits the [documented dry run](guide/configuration.md#dry-run). Qualify
the library-level promise of load-time checking and improve the diagnostic
to mention a missing multiline argument. Keep dry runs side-effect free.

## Conventions worth preserving

Compared the latest tagged releases returned by GitHub at review time.
Where languages differ, prioritize familiar behavior and natural Dart calls.

| Area | Evidence and decision |
| --- | --- |
| Registration | [Ruby DSL][ruby], [JS support code][js-glue] and [Godog][go] differ on registration. Keep `Given`/`When`/`Then` constructors in ordered `List<Glue>` values. Match by expression independent of keyword. No need for annotation scanning or global registration. |
| State and hooks | [JS runner][js-run] recreates World per retry and retries failed attempts. [JS hooks][js-hooks] use declaration order and reversed cleanup. [JVM Before][before] and [After][after] default to 10000. Keep Dart's default 0 with its ordering rules, typed context constructors and synchronous factories. Explain the offset to JVM users. Preserve the deliberate rule that pending or skipped step guards suppress the body; JS checks specifically for failure. |
| Data and conversions | [JVM tables][table] support slicing and typed projections. [JS `rows()`][js-table] drops the header; Dart's equivalent for the rows is `table.rows(1).raw` on a nonempty table. Prefer `asMaps` and `asMap` over duplicate aliases. Resolve the direction issue above. |
| Execution | [Godog subtests][go-run] support the native-runner approach. Keep `dart test`, `testWidgets`, `features`, `names`, string `plugins` and code-only `observers`. [JS dry runs][dry] tolerate undefined/ambiguous steps; Dart fails them. Keep the stricter CI signal and document that portability difference. Avoid adding [JS-only configuration][config] without demand. |
| Dart API design | [Effective Dart][dart] allows `Function` for multiple signatures. Keep it for variable arity, favor typed constructors for fixed signatures, document the 12-position limit, and retain named options. `Scenario`, `Step`, `TestRun`, `Plugin` and `IdScheme` are intentional implementation points. `PendingException` and `SkippedException` are also open classes: decide whether extension and implementation are intentional. [Dart modifiers][mods] make later tightening and new sealed variants compatibility-sensitive. |
| Flutter | Keep native assertions, explicit `resetForRetry` and separate tester scope. [Widget limitations](guide/flutter.md) include source navigation and shared state. Use prefixes or `hide DataTable, Step` with Material where necessary. |

## Fit with the Dart Cucumber packages

Checked the resolved package sources against pub.dev's latest versions.

- [Messages 35.0.0][messages]: retain the real protocol objects, native
  `Duration`, explicit status mapping and NDJSON round trips. Define ownership
  of nested collections. Treat changes to exported protocol types as API
  reviews. Document why terminal delivery and close failures can only affect
  the awaited result after the final envelope has been emitted.
- [Gherkin 43.1.2][gherkin]: `generateMessages(data, uri, options)` already
  supplies source, document, pickles and parse errors. Keep injected IDs and
  named `FeatureSource(uri:, data:)`. The runner should own selection and
  execution; avoid a parallel public syntax tree.
- [Expressions 20.3.0][expressions]: keep `ParameterType.single` for inference,
  `preferForRegexpMatch` and `useForSnippets: true` (also [Ruby][ruby];
  [JVM][param] defaults false). Prefix the sibling import as `ce`. Its
  transformer accepts `List<String?>`; glue adds positional arguments, World
  and async conversion. The [adapter](../packages/cucumber_core/lib/src/expressions/parameter_types.dart)
  observes registration during superclass construction and walks an AST;
  [capture offsets](../packages/cucumber_core/lib/src/expressions/tree_regexp.dart)
  need additional work beyond ordinary matching. Test minimum and latest
  compatible versions against identical built-ins, optional groups, Unicode,
  adjacent parameters, alternation and generated snippets. Ask upstream for
  public built-in enumeration before relying long-term on constructor behavior.

## Release decision

1. Protect execution and diagnostics, settle comparison direction, document
   options composition, and fix the summary discrepancy. Add regressions
   using only public imports, including the native host with a mutating observer.
2. Trial a shared Dart/Flutter suite and an external host with a custom
   plugin. Check hook failures, filtering, timeouts, retries, merged reports,
   and cleanup. Review any baseline diff and run the full CI matrix.
3. Track distribution separately. All three manifests say `publish_to: none`.
   pub.dev returned 404 for the three local names, `cucumber_tag_expressions`,
   `cucumber_ci_environment`, `cucumber_html_formatter`, `cucumber_query`
   and dev-only `cucumber_compatibility_kit`. Replace Git/path dependencies
   and Flutter's override as appropriate, validate the dev dependency, run
   publish dry runs and test clean consumers. Publish core, Dart, then Flutter.
4. Prefer a coordinated `0.1.x` pilot. Under [pub versioning][versions], use
   `0.2.0` for breaking changes to that line. Freeze when the behavior above
   is tested and the consumer trial no longer calls for breaking changes.

[pin]: https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples
[head]: https://github.com/cucumber/compatibility-kit/tree/fd40c778a0943ca63cc259ea188a45932f32a920/devkit/samples
[table]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/datatable/src/main/java/io/cucumber/datatable/DataTable.java
[before]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/Before.java
[after]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/After.java
[param]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/ParameterType.java
[ruby-table]: https://github.com/cucumber/cucumber-ruby/blob/v12.0.1/lib/cucumber/multiline_argument/data_table.rb
[ruby]: https://github.com/cucumber/cucumber-ruby/blob/v12.0.1/lib/cucumber/glue/dsl.rb
[js-glue]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/support_code_library_builder/index.ts
[js-run]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/runtime/test_case_runner.ts
[js-hooks]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/support_files/hooks.md
[js-table]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/models/data_table.ts
[config]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/configuration.md
[dry]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/dry_run.md
[go]: https://github.com/cucumber/godog/blob/v0.16.0/test_context.go
[go-run]: https://github.com/cucumber/godog/blob/v0.16.0/README.md
[dart]: https://dart.dev/effective-dart/design
[mods]: https://dart.dev/language/class-modifiers-for-apis
[versions]: https://dart.dev/tools/pub/versioning
[messages]: https://pub.dev/documentation/cucumber_messages/35.0.0/cucumber_messages/
[gherkin]: https://pub.dev/documentation/cucumber_gherkin/43.1.2/cucumber_gherkin/
[expressions]: https://pub.dev/documentation/cucumber_expressions/20.3.0/cucumber_expressions/
