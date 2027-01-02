# Cucumber Dart: public API freeze assessment

**Follow-up:** Findings 2 and 3 below describe the reviewed revision.
The [interruption tests](../packages/cucumber_core/test/plan/interruption_test.dart)
now cover startup, synchronous observer cancellation, ordered delivery,
late completion and retry suppression. World and tester getters reject
expired attempts. The [configuration guide](guide/configuration.md) now
shows a tested generic filter for finding 4. The documentation and widget
tests serialize their access to the example. Finding 1 remains open.

Reviewed `d1b6282` on 2027-01-01. **Keep the authoring API and start a
coordinated pilot. Hold the package-wide 1.0 freeze.** The most consequential
remaining issue for suite authors is a custom parameter that silently matches
the wrong step. For host authors it is interruption: a cancelled scenario
can still perform its actions. Both have small public-import reproductions.

The [previous review](freeze-review.md) describes an older revision. Its
observer isolation, result mutation, table direction, widened receiver,
World diagnostic and multiline findings have been addressed. Sequential
replay and open outcome exceptions now have explicit contracts. The new
findings below concern different paths.

## Decisions for the five libraries

| Library | New names | Recommendation |
| --- | ---: | --- |
| `cucumber_core.dart` | 39 | Keep the vocabulary and constructor shapes. Settle which parameter fragments are legal and when World access expires. |
| `engine.dart` | 30 | Hold. Define interruption across startup, delivery, retries and shutdown. Check Messages ordering with two observers. |
| `cucumber.dart` | 12 | Keep native declaration, typed options and report APIs. Decide whether a separately inferred shared filter needs a dedicated API. I would keep typed `merge` and teach the generic helper below. |
| `hosting.dart` | 3 | Keep the callback. A separate consumer successfully wrapped the native declarer. Require interruption tests before promising its lifecycle. |
| `cucumber_flutter.dart` | 4 | Keep the native widget host, mixin and explicit reset. Enforce tester lifetime across retained callbacks and retries. |

These 88 distinct declarations include an extension. The [baseline](public-api.json)
also checks the re-exported namespaces. A policy of holding signatures steady
during the pilot is reasonable now. None of the findings requires a new public
name. Changing which glue loads, which callbacks run or which getter throws
can still break programs. The [policy](public-api.md) covers all five libraries.

## Findings from a separate consumer

### 1. A custom parameter can turn a non-match into a pass

Run a one-step scenario with `Given a`, then `Given aa`, separately. Use
either the first two declarations together or the last declaration alone:

```dart
ParameterType.single('pair', r'(a)\1', (s) => s),
Given('{pair}', (String s) {}),

Given(RegExp(r'^(a)\1$'), (String s) {}),
```

| Text | Direct RegExp step | `{pair}` step | Expressions 20.3.0 compiled regexp |
| --- | --- | --- | --- |
| `a` | undefined | **passed** | matches |
| `aa` | passed | **undefined** | no match |

The sibling's `createCucumberExpression` wraps the fragment in another
capture, producing `^((a)\1)$`. The numeric reference now points at the
open outer capture. The runner uses that compiled regexp for matching.
The [offset implementation](../packages/cucumber_core/lib/src/expressions/tree_regexp.dart)
renumbers references for measurement *after* composition, too late to
correct this. This is shared with Expressions, so a parity test alone
would pass.

**Before freeze:** report the minimal example upstream. Until composition
preserves references, reject unsupported numeric references at
[glue loading](../packages/cucumber_core/lib/src/glue/support_code_library.dart)
with a located `GlueException`, as for unsupported flags. Distinguish
escaped backslashes and character classes. Check lists, preceding parameters,
repeated parameter types and direct RegExp steps. Keep direct steps available
for patterns requiring backreferences. Test the intended language of each
pattern alongside sibling agreement.

### 2. Interruption can run user code or produce an invalid event sequence

This case needs no plugin, timer or custom scheduler:

```dart
import 'package:cucumber_core/engine.dart';

Future<void> main() async {
  var calls = 0;
  final plan = SuitePlan.create(
    features: [
      const FeatureSource(
        uri: 'x.feature',
        data: 'Feature: A\n Scenario: B\n  Given red\n  Then blue\n',
      ),
    ],
    glue: [Given('red', () { calls++; }), Then('blue', () { calls++; })],
  );
  final node = plan.pickles.single;
  final pending = plan.runPickle(node);
  plan.abortPickle(node);
  final result = await pending;
  print([calls, result.status, (await plan.finish()).success]);
}
```

Observed `[2, Status.passed, false]`. The overall run is red, but both
actions happened. [`runPickle`](../packages/cucumber_core/lib/src/plan/suite_plan.dart)
adds the node to `_running` before awaiting startup. `abortPickle` marks
the run failed, then the [runner](../packages/cucumber_core/lib/src/runtime/test_case_runner.dart)
finds no active attempt. Startup resumes without a cancellation check.
The native host normally awaits startup in `setUpAll`; this reproduction
uses the public engine's automatic startup.

For the other probes, await `plan.start()` first. Register a synchronous
`CallbackPlugin` before a `CollectingPlugin`. In the callback call
`plan.abortPickle(node)` once on the indicated envelope. Count calls to
the World factory and the two step bodies. Only the retry probe throws
from the first `red` call and uses the retry.

| Abort point | Observed |
| --- | --- |
| `testCase` | World created, both bodies ran, case passed, run failed. |
| `testCaseStarted` | World created. Collector received case finish before case start, then an unmatched step start. |
| First `testStepFinished` | One body ran. Collector received two finishes for the first step and a second start after case finish. |
| `testCaseFinished` with `willBeRetried: true` | Two Worlds, three body calls, final case passed, run failed. |

The [bus](../packages/cucumber_core/lib/src/runtime/message_bus.dart) can
deliver nested emissions before it has delivered the initiating event to
all observers. Copying payloads protects data but cannot order these calls.

**Before freeze:** give each invocation a cancellation state from admission
through the last retry. Check it after startup and before new user code or
another attempt. Specify the interrupted result, including zero attempts.
Already-running arbitrary Dart work cannot always be cancelled. Prevent new
work. Serialize nested delivery or explicitly reject reentrant control calls
before changing state. Test both observer orders, asynchronous delivery,
balanced event IDs, `finish()` during execution and subsequent deliberate
replay. Keep the existing distinction between host interruption and a
retryable attempt timeout.

### 3. A retained zone can expose an expired tester

In a widget suite, declare `late void Function() inspect;`. Inside a step
taking `FlutterWorld w`, save this callback and invoke it from
`AfterAll(() => inspect())`:

```dart
inspect = Zone.current.bindCallback(() {
  print(w.tester.runtimeType);
  print(w.scenario.name);
  print(w.parameters);
  w.log('late');
});
```

With `dart:async` imported, the first three reads returned `WidgetTester`,
`Purchase` and `{}` after the test. Logging threw `StateError` for the
finished scenario (caught in the probe). Ordinary direct access in `AfterAll`
is a different case. A retained callback restores the old zone.
[FlutterWorld](../packages/cucumber_flutter/lib/src/flutter_world.dart)
looks up a tester by zone key, and [World](../packages/cucumber_core/lib/src/world/world.dart)
checks the context type. Neither lookup proves the scope is still active.

**Before freeze:** enforce the documented tester lifetime with an expiring
scope. Decide whether late World reads should throw or explicitly support
historical reads. I recommend throwing for live getters and letting callers
save values they need. Exercise an old callback during retry, the next
scenario and teardown. Preserve access across ordinary awaited work and
during reset. This probe establishes stale access; it did not exercise
widget operations on an expired tester.

### 4. Options: a usability decision, lower priority

`final smoke = CucumberOptions(tags: '@smoke');` infers `CucumberOptions<Object>`.
`CucumberOptions(world: Cart.new).merge(smoke)` gets
`argument_type_not_assignable`. The inline equivalent works by contextual
inference. The [widened receiver tests](../packages/cucumber/test/options_test.dart)
cover a different direction. A selective `show CucumberOptions` also excludes
`CucumberOptionsMerge`, as explained in the [guide](guide/configuration.md).

For filters shared across typed suites, a helper preserves inference:

```dart
CucumberOptions<W> smoke<W extends Object>(CucumberOptions<W> base) =>
    base.merge(CucumberOptions(tags: '@smoke'));
```

Keep the static protection against incompatible World factories. Consider a
separate settings type only if real users regularly need collections of
factory-free overlays. An additive helper can wait.

## Conventions and portability

Checked the tagged sources below against GitHub's latest releases and the
resolved Dart sources against pub.dev. The strongest common convention is
how scenarios behave. Registration, configuration and table access differ
across languages.

| Concern | Comparison and recommendation |
| --- | --- |
| Glue | [JS][js-glue] exports keyword helpers, [Ruby][ruby] uses a DSL and [Godog][go] registers functions on a context. Keep composable `List<Glue>` and `Given`/`When`/`Then` constructors, keyword-independent matching, explicit factories and no scanning. Do not expand the sealed family just to provide `And` or `But`. |
| World, hooks and retries | [JS][js-run] creates a new World per attempt, reverses cleanup and retries failed cases. Keep these, and ascending numeric setup order with descending teardown. [JVM][before] defaults to 10000; Dart uses 0. Preserve Dart's stronger guard rule: pending and skipped guards suppress the body too. JS checks specifically for failure. Ruby `Around` would require new lifecycle semantics; defer it. |
| Selection and outcomes | [Godog subtests][go-run] support the native runner choice. Keep `dart test`, `testWidgets`, tags, native assertions and Cucumber-managed retries. Document the migration difference: [JS dry runs][dry] tolerate undefined and ambiguous steps; Dart fails them. Dry runs cannot prove conversions or callback execution. |
| Tables | Keep `expected.diff(actual)`, `rows(from, [to])`, typed projections and conversion constructors, close to [JVM][table]. [JS `rows()`][js-table] removes the header; use `rows(1).raw` for a nonempty table. Avoid duplicate aliases. |
| Dart callback and type design | [Effective Dart][dart] allows `Function` for unions of signatures. Keep it only where arity varies; prefer `Before.scenario`, `AfterStep.step` and `ParameterType.single` when applicable. Document the 12-position total including World and multiline inputs. Keep `FutureOr` for sync/async glue and named options. |
| Evolution | [Dart modifiers][mods] make sealed variants and external implementations consequential. Treat new enum cases, sealed variants, required interface members and changes to native declarer parameters as breaking. Preserve the deliberate extension points in the [inventory](public-api.md). Keep `src/` and `@internal` out of consumer examples. |

### The Dart siblings

* [Messages 35.0.0][messages]: keep actual `Envelope` instances, explicit
  status mapping, native time types and NDJSON round trips. The public
  plugin and engine contracts expose protocol types. Review major upgrades
  as possible public breaks. Test nested collection isolation and event
  relationships separately. The awaited result can include terminal delivery
  or close errors that cannot appear in an already emitted report.
* [Gherkin 43.1.2][gherkin]: the [loader](../packages/cucumber_core/lib/src/gherkin/source_loader.dart)
  delegates to `generateMessages(data, uri, GherkinOptions(...))` with injected
  IDs. Keep named `FeatureSource` arguments, unique source URIs and the
  source index. Selection and execution belong in the runner. Avoid a second
  public AST or a local Markdown parser.
* [Expressions 20.3.0][expressions]: preserve `preferForRegexpMatch` and
  `useForSnippets: true` (also Ruby; [JVM][param] defaults false). Prefix
  sibling imports. Its `ParameterType` takes a nullable capture list; the
  runner adds positional captures, World and asynchronous conversion. The
  [adapter](../packages/cucumber_core/lib/src/expressions/parameter_types.dart)
  intercepts registrations during superclass construction and walks the
  public AST. Ask upstream for supported built-in enumeration and group
  spans. Run differential tests for defaults, optional and adjacent captures,
  Unicode, alternatives, fragments and snippets on dependency upgrades.
  The three current minimum versions also happen to be the latest.

## Evidence and release gates

Windows, Dart 3.14.0, Flutter 3.50.0 stable. All package runs used seed 137.

| Check | Result |
| --- | --- |
| `dart analyze --fatal-infos` in both workspaces | Clean |
| `dart run tool/public_api.dart`; `dart test tool/public_api_test.dart` | 5 libraries, 88 declarations; 3 passed |
| Core and Dart host `dart test` | 260 passed / 2 skipped; 423 passed / 3 skipped |
| Flutter | First run 24 passed / 1 failed concurrently with Dart host; isolated `flutter test --no-pub` 25 passed |
| External consumer | Offline resolution outside both workspaces with local paths and core override. Shared Cart glue, `@buy` filter excluding an undefined scenario, failing first attempt and custom `Plugin` passed under both hosts. Native wrapper received line 3 and tag `buy`; widget reset ran; both observers saw attempts 0, 1 and success. Positive sources analyzed cleanly; the two negative options probes produced the expected diagnostics. |

The first Flutter run printed five passed scenarios but the file contained
one completed case. The [Dart docs test](../packages/cucumber/test/docs_test.dart)
cleans the example build directory and runs the [Flutter guide](guide/flutter.md),
including `flutter test --tags smoke` and `flutter test --plain-name "Adding an item"`,
while the [widget test](../packages/cucumber_flutter/test/end_to_end_test.dart)
reads the same destination. The file subsequently contained only the “Adding an item” case.
This is consistent with competing writers. Isolate fixture directories or
serialize these checks in one checkout. There is insufficient evidence here
to attribute the failure to a single runner's merge logic.

The [CCK results](compatibility.md) remain 47/49 on **each** of `SerialHost`
and `dart test`. The [pin][pin] and [upstream snapshot][head] share the same
49-directory sample tree `d14b7c52c54b58811703e21b4f41a2cc986e5d52`.
The comparator normalizes IDs and ignores some diagnostics, timing and
snippet text. Flutter has separate tests. Markdown needs upstream support;
the reference runner's `--error` switch belongs in fault-injection tests.
Neither gap justifies an extra public option.

1. **Pilot:** pin the Git revision. Preserve the five namespaces, resolve
   findings 1–3 and add public-import regressions. Review changes to behavior
   even when the signature baseline stays green.
2. **Freeze:** rerun the OS and minimum SDK matrix, coverage and mutation
   jobs, plus a real downstream project maintained independently. The small
   external consumer here was purpose-built. This review did not run those
   matrices, upstream language suites or a clean hosted installation.
3. **Distribution:** all three manifests disable publication. The pub.dev
   package API returned 404 for the three local names, `cucumber_tag_expressions`,
   `cucumber_ci_environment`, `cucumber_html_formatter`, `cucumber_query`
   and dev-only `cucumber_compatibility_kit`. Resolve Git/path dependencies
   and the Flutter override, validate the dev pin, run publish dry runs and
   clean consumer installs in core → Dart → Flutter order. Under [pub
   versioning][versions], a coordinated 0.1.x pilot can use 0.2.0 for breaks.

[js-glue]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/support_code_library_builder/index.ts
[js-run]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/runtime/test_case_runner.ts
[dry]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/docs/dry_run.md
[js-table]: https://github.com/cucumber/cucumber-js/blob/v13.3.0/src/models/data_table.ts
[before]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/Before.java
[param]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/cucumber-java/src/main/java/io/cucumber/java/ParameterType.java
[table]: https://github.com/cucumber/cucumber-jvm/blob/v8.1.0/datatable/src/main/java/io/cucumber/datatable/DataTable.java
[ruby]: https://github.com/cucumber/cucumber-ruby/blob/v12.0.1/lib/cucumber/glue/dsl.rb
[go]: https://github.com/cucumber/godog/blob/v0.16.0/test_context.go
[go-run]: https://github.com/cucumber/godog/blob/v0.16.0/README.md
[dart]: https://dart.dev/effective-dart/design
[mods]: https://dart.dev/language/class-modifiers-for-apis
[versions]: https://dart.dev/tools/pub/versioning
[messages]: https://pub.dev/documentation/cucumber_messages/35.0.0/cucumber_messages/
[gherkin]: https://pub.dev/documentation/cucumber_gherkin/43.1.2/cucumber_gherkin/
[expressions]: https://pub.dev/documentation/cucumber_expressions/20.3.0/cucumber_expressions/
[pin]: https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples
[head]: https://github.com/cucumber/compatibility-kit/tree/fd40c778a0943ca63cc259ea188a45932f32a920/devkit/samples
