# Cucumber Dart: public API readiness

Historical review of `1207a21` on 2027-01-01. This is a recommendation for the
[public API inventory](public-api.md), not a stability announcement.

**Follow-up:** Findings 1–4 now have fixes and regression tests; finding 5
is documented and tested. See the [pilot decisions](public-api.md#decisions-for-the-pilot).
The reproductions below describe the original revision and use its positional
`FeatureSource` constructor. Current callers pass `uri:` and `data:`.

**Ready for pilot suites from Git. Hold the 1.0 freeze.** Keep the authoring
model. The most serious issue is a successful engine result when asynchronous
World creation fails. Several other cases affect whether the same glue matches,
when invalid code fails, and whether downstream tools can identify scenarios.
These are worth settling before consumers depend on today's behavior.

## Decision by library

The counts are distinct names introduced by explicit `show` lists at this
revision, excluding re-exports. Constructors, named arguments, members,
implemented interfaces and behavioral promises increase the actual commitment.

| Public library | New names | Recommendation |
| --- | ---: | --- |
| `cucumber_core.dart` | 39 | Keep `Given`/`When`/`Then`, hook names, World, typed conversions, outcomes and Messages plugins. Settle factory failures, parameter patterns and hook behavior before freezing. |
| `cucumber.dart` | 11 | Keep `cucumber`, options, suites, attachments and reports. Clarify the type of a World introduced by a later options layer. Test consumers using shared configuration. |
| `cucumber_flutter.dart` | 4 | Keep `cucumberWidgets`, the matching suite and tester access. Pilot as a widget-test host after the shared fixes. Preserve explicit retry reset. |
| `engine.dart` | 30 | Highest long-term cost. Enforce source identity. Decide whether consumers should construct nodes, rely on sealed variants, or implement every context. Get feedback from an independent host author. |
| `hosting.dart` | 3 | Keep provisional until another native adapter exercises location, timeouts, retries and late errors. Three names include a callback contract that can be expensive to extend. |

The package versions govern all five libraries. Calling one library advanced
doesn't exempt it from compatibility promises. If a smaller stable surface is
important, narrow exports or explicitly mark experimental contracts and state
their policy before the first stable release.

## Evidence and limits

Windows, Dart 3.14.0, Flutter 3.50.0, existing resolved dependencies:

| Check | Observed |
| --- | --- |
| `dart analyze --fatal-infos` at root and in `packages/cucumber_flutter` | Both clean |
| `dart test` in `packages/cucumber_core` | 252 passed, 2 skipped |
| `dart test` in `packages/cucumber` | 416 passed, 3 skipped, including one intentional native skip |
| `flutter test --no-pub` in `packages/cucumber_flutter` | 24 passed |
| `dart test tool/coverage_test.dart` | 20 passed; this tests the checker |
| `dart doc` in each package | Five libraries generated, zero warnings or errors |

The [CCK report](compatibility.md) holds up: 47 of 49 samples on **each**
of `SerialHost` and `dart test`. Compared all 163 file paths and Git blob IDs
under `devkit/samples` at the [pin][cck-pin] and [upstream snapshot][cck-head]:
identical. That establishes sample freshness only. The comparator normalizes
IDs, skips some fields including exception detail, snippet code and timing,
and permits extra fields. Flutter has separate end-to-end tests, no equivalent
47/49 claim. Markdown needs parser support; `test-run-exception` uses a
reference-runner fault switch. Neither warrants a new public switch. Exercise
internal failure reporting by fault injection.

These are local results and source comparisons. The full OS/minimum-SDK,
coverage and mutation matrices, fresh published installation, and upstream
language test suites were outside this run.

## Reproduced through public imports

The probes used `package:cucumber_core/engine.dart` and `CucumberOptions`
from `package:cucumber/cucumber.dart`, without `src/` imports. The Dart
analyzer accepted them. The suggested fixes below are release criteria.

### 1. A failed async World factory can produce a green run

```dart
import 'dart:async';
import 'package:cucumber_core/engine.dart';

Future<void> main() async {
  final escaped = <Object>[];
  await runZonedGuarded(() async {
    final plan = SuitePlan.create(
      features: [
        const FeatureSource('a.feature',
            'Feature: Example\n  Scenario: one\n    Given red\n'),
      ],
      glue: [Given('red', () {})],
      world: () async { throw StateError('factory failure'); },
    );
    print((await const SerialHost().run(plan)).success);
  }, (error, stack) => escaped.add(error));
  print(escaped);
}
```

Observed `true` and `[Bad state: factory failure]`. The outer zone records the
uncaught error. A native test runner could separately fail the test. A returning
`async` factory also passed a `Future<Shop>` to an `Object` step. A synchronous
throw correctly failed even an empty scenario.

`W extends Object` permits a Future as W. The [runner](../packages/cucumber_core/lib/src/runtime/test_case_runner.dart)
assigns the result directly at line 258. Prefer synchronous creation plus
async initialization in `Before`: explicitly reject Future-returning factories,
including widened factories returning a Future at runtime, and handle their
errors. Alternatively, support `FutureOr<W>` deliberately across **all**
entry points, with inference, timeout and retry tests. Require consistent
results in Messages, the awaited run and the native host, with no escaped error.
This decision can affect public signatures.

### 2. Two sources with one URI can share a pickle ID

Use the example above with no factory and two `FeatureSource`s named
`a.feature`, changing only `Scenario: one` to `Scenario: two` in the second.
Supply a `CollectingPlugin` and read the two `pickle` envelopes. Both had ID
`0bf456154b0fad78-3`; the run succeeded. A consumer indexing by ID cannot tell
which scenario a test case references.

The [default scheme](../packages/cucumber_core/lib/src/runtime/ids.dart)
restarts its per-URI counter on each load. The [loader](../packages/cucumber_core/lib/src/gherkin/source_loader.dart)
accepts repeats; the plan tree also groups by URI. Reject repeated source URIs
within one plan before delivery, including identical text, and document the rule
for `loadAll`. Test both ID schemes. Preserve stable IDs across separate runs:
that supports [report merging](../packages/cucumber/lib/src/merge.dart).
This probe targets callers supplying in-memory features directly.

### 3. A caller can change an existing glue declaration

Create `patterns = ['red']`, register
`ParameterType<String>('color', patterns, (String s) => s)` and
`Given('{color}', (String s) {})` in one `CucumberOptions`. Run the red
feature, assign `patterns[0] = 'blue'`, and create another plan from the same
options. Result: `passed` then `undefined`.

[Glue](../packages/cucumber_core/lib/src/glue/glue.dart) promises immutability,
but `ParameterType.regexp` retains the input list. Snapshot lists at
construction and expose an unmodifiable view of the copy. Test mutations
through both references and keep the existing load-time validation of bad
elements. This fix can preserve signatures.

### 4. Unicode parameter patterns silently change meaning

`RegExp(r'^.$', unicode: true).hasMatch('🥒')` returned true. With
`ParameterType<String>('emoji', RegExp(r'.', unicode: true), (String s) => s)`
and `Given('{emoji}', (String s) {})`, `Given 🥒` was undefined.
The [loader](../packages/cucumber_core/lib/src/glue/support_code_library.dart)
uses pattern text, and Expressions 20.3.0 also extracts `.pattern`, rejecting
case-insensitive and multiline flags. Unicode and dot-all semantics are lost
when composing expressions. Reject unsupported flags with a located
`GlueException` or preserve them end to end. Cover lists and compare direct
RegExp steps separately. Raise the discrepancy upstream too.

### 5. Options preserve the receiver's World type

`CucumberOptions(world: Shop.new).merge(CucumberOptions(tags: '@smoke'))`
preserves `Shop`. Reversing those layers with a separately inferred, untyped
base gives `CucumberOptions<Object>`. A body taking an incompatible `DateTime`
then passed glue loading and failed during execution. The [type check](../packages/cucumber_core/lib/src/expressions/parameter_types.dart)
intentionally treats `Object` as untyped. This is a limit of the documented
validation promise, not type corruption in Dart.

Keep [merge](../packages/cucumber/lib/src/options.dart) typed to its receiver.
Teach `base.withWorld(Shop.new)` or `CucumberOptions<Shop>(...)` for this
common configuration-first path. Add both directions to consumer tests and
qualify the load-time guarantee in the guide. No merge redesign needed.

## Comparison with flagship implementations

Compared released sources, using JS for lifecycle, JVM for typed glue, Ruby for
the World and DSL, and Go for native runner integration. They differ enough
that matching every spelling or default would give Dart a less coherent API.

| Area | Evidence and recommendation |
| --- | --- |
| Step registration | [JS exports][js-api], [Ruby DSL][ruby] and [Go registration][go] use different registration mechanisms. Keep ordinary Dart constructors and ordered, composable lists. Keywords document intent; matching ignores the keyword. Avoid global registration, annotations requiring generation, and `And`/`But` aliases. |
| State and retry | [JS World][js-world] and [retry implementation][js-run] support fresh state per attempt and retry on `FAILED`. Keep that split, including no World in run hooks. `World` as an optional mixin and a typed first parameter are natural Dart choices. Ruby's [World helpers][ruby-world] support the familiar `pending`, `log` and `attach` vocabulary. |
| Hooks | [JS hooks][js-hooks] use declaration order and reverse teardown. JVM [Before][j-before] and [After][j-after] add ascending/descending numeric order, default 10000. Dart combines both with default 0. Keep 0 and explain it to JVM users. Ruby also offers `Around`; adding it would require a lifecycle design and could break exhaustive switches. Defer it. |
| Step guards | Dart stops remaining guards and the body on any non-pass; [JS 13.3.0][js-run] tests specifically for `FAILED` before invoking the body. Retain Dart's documented skip/pending semantics if intentional. Lock down body execution, `AfterStep` status and emitted events with examples. |
| Tables and doc strings | [JVM table types][j-types] and [DataTable][j-table] justify entry, row, cell and table conversion, `asMaps`, `asLists` and `diff`. [JS][js-table] has `hashes`, `rowsHash` and `rows()` without the header. Dart `rows(from, [to])` slices. Document that migration trap; avoid duplicate aliases. [JS argument ordering][js-args] supports both multiline inputs. |
| Parameters and hooks | [JVM Scenario][j-scenario] strongly resembles Dart's context properties. [JVM ParameterType][j-param] defaults snippets off; [Ruby][ruby] and Dart Expressions default on. Keep the Dart default and `preferForRegexpMatch` spelling. |
| Native tests and options | [Godog][go-run] integrates with Go subtests. Keep `dart test` and `testWidgets`, native filtering and assertions. [JS configuration][js-config] uses `paths`, `name`, `format`; keep Dart's `features`, `names`, `plugins` and separate code-only `observers`. Explain precedence and `tags` conjunction. A standalone runner, retry tag filters and device tests can wait. |

## Dart and sibling-package conventions

- [Messages 35.0.0][messages]: keep `Envelope` as the interchange type,
  NDJSON helpers, explicit status conversion and native `Duration` internally.
  Public interfaces expose protocol types, so review each major dependency
  change as a possible breaking change. Freeze ID relationships, ordering and
  final-result semantics; avoid promising literal generated IDs or console text.
  A plugin close failure can change `TestRunResult` after the terminal envelope.
- [Gherkin 43.1.2][gherkin]: `generateMessages` with `GherkinOptions` and an
  injected ID generator already supplies documents, pickles and parse errors.
  Keep the parser behind that boundary. The Dart signatures put `data, uri`
  in `generateMessages` but `uri, data` in `FeatureSource`. Prefer
  `FeatureSource({required String uri, required String data})` before freeze:
  two adjacent strings can be swapped undetected. This is a proposed breaking
  change, worth deciding while host consumers are few.
- [Expressions 20.3.0][expressions]: its `ParameterType` transforms
  `List<String?>`; glue adds positional captures, async and World access.
  Keep distinct types with a prefixed import (`as ce`). Prefer
  `ParameterType.single` for inference. The private registry subclass discovers
  defaults by intercepting registration during superclass construction; the
  engine also parses the AST and reconstructs group offsets. Test against
  minimum and newest compatible versions for built-ins, optional captures,
  alternation, Unicode and offsets. Request a supported built-in enumeration
  and group spans upstream. Keep this adaptation private.
- [Effective Dart][design] explicitly allows `Function` for a union of callback
  shapes. Retain it where arity varies. Prefer typed context constructors
  (`Before.scenario`, `AfterStep.step`, `BeforeAll.run`) and document the
  12-required-positional limit, including World and multiline arguments.
  Use prefixes for Messages and Expressions, and hide `DataTable` and `Step`
  from Material when needed. Keep `log`; prefix `dart:math`.
- [Dart class modifiers][modifiers]: `abstract interface` permits external
  implementations, including mocks. Decide whether `Scenario`, `Step` and
  `TestRun` should carry this promise. Keep `Plugin` and `IdScheme`
  implementable. `CucumberPlatform` currently permits both extension and
  implementation. Count new sealed variants, enum cases and required
  interface members as breaking. Public node constructors have limited value
  for execution because `runPickle` requires the plan's own node identity.
  Keep them only if synthetic trees are a supported tooling use case.

## Release checklist

1. Resolve findings 1–4, document 5 and add regression tests. Decide on
   `FeatureSource`, node construction, extension rights and guard behavior.
2. Capture a machine-readable baseline for all five libraries, following
   re-exports and excluding `@internal`. Compare signatures, defaults, generic
   bounds, nullability, callback shapes, modifiers and enum order in CI.
   Compile external fixtures for a custom World, plugin, platform, ID scheme,
   native declarer and Flutter retry reset. Include negative analyzer tests.
3. Run the full CI matrix and a consumer trial with shared options, a custom
   formatter and a second host. Verify async failures, per-attempt state,
   filtered suites and merged reports. Document [Flutter limitations](guide/flutter.md),
   especially test locations, shared widget state and report correlation.
4. Handle distribution separately. On the review date pub.dev returned the
   three sibling versions above. The registry API returned 404 for all three
   local packages and `cucumber_tag_expressions`, `cucumber_ci_environment`,
   `cucumber_html_formatter`, `cucumber_query` and `cucumber_compatibility_kit`.
   All local manifests disable publication. Replace runtime Git dependencies,
   publish core before the Dart host, and replace Flutter's path dependency
   and local override. Check the dev-only CCK pin in publish validation.
   Run `dart pub publish --dry-run` per package and test clean installation
   without overrides. Follow the [publishing plan](design.md#141-publishing).
5. Use a coordinated `0.1.x` pilot when distribution permits. Under [Dart
   versioning][versions], reserve `0.2.0` for breaking revisions to `0.1.x`.
   A 1.0 decision should rest on consumer evidence and compatibility checks;
   49/49 CCK alone would leave API stability untested.

[cck-pin]: https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples
[cck-head]: https://github.com/cucumber/compatibility-kit/tree/44942c4ca4bacd774c37a00ca4901b21fdeab072/devkit/samples
[js-api]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/index.ts
[js-world]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/support_files/world.md
[js-hooks]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/support_files/hooks.md
[js-run]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/runtime/test_case_runner.ts
[js-config]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/configuration.md
[js-table]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/models/data_table.ts
[js-args]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/step_arguments.ts
[j-before]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/Before.java
[j-after]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/After.java
[j-scenario]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/Scenario.java
[j-param]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/ParameterType.java
[j-types]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/DataTableType.java
[j-table]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/datatable/src/main/java/io/cucumber/datatable/DataTable.java
[ruby]: https://github.com/cucumber/cucumber-ruby/blob/v12.0.1/lib/cucumber/glue/dsl.rb
[ruby-world]: https://github.com/cucumber/cucumber-ruby/blob/v12.0.1/lib/cucumber/glue/proto_world.rb
[go]: https://github.com/cucumber/godog/blob/v0.16.0/test_context.go
[go-run]: https://github.com/cucumber/godog/blob/v0.16.0/README.md
[messages]: https://pub.dev/documentation/cucumber_messages/35.0.0/cucumber_messages/
[gherkin]: https://pub.dev/documentation/cucumber_gherkin/43.1.2/cucumber_gherkin/
[expressions]: https://pub.dev/documentation/cucumber_expressions/20.3.0/cucumber_expressions/
[design]: https://dart.dev/effective-dart/design
[modifiers]: https://dart.dev/language/class-modifiers-for-apis
[versions]: https://dart.dev/tools/pub/versioning
