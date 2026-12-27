# Cucumber Dart engineering audit — 26 December 2026

> **Historical snapshot.** The findings and line references below describe the audited code before remediation.
> The following index records the subsequent changes on `main`. The guide describes current behavior.

| Finding | Implementation and regression coverage |
|---|---|
| R1 | `7979d21` — interrupted executions, native watchdog and attempt deadline |
| R2 | `d95027b` — late asynchronous errors and originating step |
| R3 | `33ac7df` — stopped guards and cleanup |
| R4 | `da5ba2f`, `43e1f0b` — native matching, scoped modifiers and older SDKs |
| R5 | `58d0f38` — Flutter binding exceptions recorded at run level |
| R6 | `cc7d422`, `53cb9ef` — observer isolation, ordered asynchronous writes and cleanup |
| R7 | `96e100e` — widget unmount and explicit reset contract |
| R8 | `488ea8f` — conflicting static report data |
| R9 | `56e0125`, `30098c2` — invocation checks, strict CLI inputs, lifecycle and artifact validation |
| R10 | `7ee950e` — typed single capture and nullable results |
| R11 | `f628256` — duplicate converted headers |
| R12 | `ca25b04` — factory failure diagnostics and dry-run isolation |
| R13 | `8330483` — validated, isolated and redacted parameter trees |
| R14 | `dc48f63` — secondary failures and timeout stacks |
| R15 | `b21aac7`, `360b2c1` — native retries and fixture navigation |

The full local runs on Dart 3.8 and 3.14 passed 176 core and 349 host tests each, with two and three
skips respectively. Flutter 3.50 passed 24 tests. The SDK, OS, docs, downgrade and eligible publication
checks also passed in GitHub Actions run `52056569246` at `0d6ccb5`.
The subsequent manifest changes passed 88 targeted host tests. The [compatibility ledger](compatibility.md)
continues to list the two excluded scenarios.

Keep the native test exit status as a required check. A failure while closing an observer can occur after
`testRunFinished` has been sent. Process IDs may recur, so use unique CI run IDs, preserve manifests and
specify `--expected-parts` for known shard layouts. File counts and lengths cannot establish artifact identity.
Flutter retries share a binding. Hosted distribution, upstream governance and additional platform support
remain separate release work.

**Decision: keep the architecture, invite upstream review now, hold a stable API and release.** Independent assessment for Andrew Friedman. This is a technical recommendation, not an endorsement by Cucumber, Dart or Flutter.

## 1. Executive summary

The most important design choice is right. A compiled pickle becomes a native test; the execution engine owns the Cucumber lifecycle; Messages connect execution to reporting. I would expect a joint design to converge on those three decisions, explicit glue and a fresh typed World per attempt. I would also keep the ordinary Dart and Flutter commands. Replacing the engine or introducing a mandatory generator would discard working integration without addressing the worst failures.

The biggest gap is **who owns completion**. The engine can certify success while the framework fails, execute a body the user explicitly skipped, or lose a late error. A real timeout left an open case and step in a successful report. A real widget test failed the binding's pending-timer check with a successful report. Those are release decisions, not cosmetic differences between reporters. Treat the native process as authoritative in CI today. Never allow a successful merge to override a failed test job.

The other foundational gaps are **matching fidelity**, **what Dart actually type-checks**, and **the identity of a run across processes**. The existing API reads well in a short example. Its safety depends on runtime callback inspection, implicit argument layouts, hidden defaults and whether a report was passed as a string or an object. I would not promise to maintain that full surface for a decade.

| Priority | Decision |
|---|---|
| P0 | Fix false success at timeout, asynchronous and Flutter boundaries; prevent skipped side effects and incorrect regex matches. Resolve distribution blockers before advertising ordinary installation. |
| P1 | Guarantee cleanup, validate conversions, isolate retries, harden merging and stabilize a much smaller public API. Restore the supported SDK checks. |
| P2 | Improve portability, diagnostics, performance measurement and documentation; extend conformance. |
| P3 | Optional conveniences such as richer snippets and a pretty console formatter. |

Evidence labels below: **reproduced** means executed here; **source** means a specific code path was inspected; **design** means a proposed tradeoff. Some reproduced behavior is documented or shared with another runner. Severity reflects impact on this product. Paths use `C/` = `packages/cucumber_core/lib/src/`, `D/` = `packages/cucumber/lib/src/`, `F/` = `packages/cucumber_flutter/lib/src/`. Numbers refer to the audited `main`.

### Baseline

`git status -sb`, `git branch -avv`, `git ls-remote origin HEAD` and the commit diff confirmed a clean `main` at `50b535133401a149ff73036d2ba68f3a7dfde2c5`, also remote HEAD. `testing/capture_group` at `979602b109` was one commit ahead and also present as a remote-tracking branch. Its 22-file delta replaces the internal tag parser with `cucumber/tag-expressions` at `e2eaf99c`, adjusts adapters, tests, benchmarks, docs and CI, disables core publication and accommodates Flutter's analyzer migration. **It does not change capture matching.** Both use HTML Formatter Git `230c708f`. The brief's tag dependency describes the second branch. I would take the Flutter fix independently and align the tag change with the hosted package's release.

Review started from `docs/design.md`, ADRs 0001–0021 and `docs/compatibility.md`; the two historical audits were background. Tests used disposable clones and separate consumer projects. No implementation edits, published packages or changes to the checked-out branch were needed. See §9 for the validation ledger and limits.

## 2. Cucumber compliance

| Area | Assessment and evidence |
|---|---|
| Gherkin and compilation | Strong. `C/gherkin/source_loader.dart:61–95` uses the official `generateMessages`; `cucumber_gherkin` 43.1.2 `lib/src/generate_messages.dart:36` feeds the compiler. Sources, documents, errors and pickles remain available. Markdown is absent. |
| Backgrounds, Rules, Outlines | Strong. CCK `backgrounds`, `rules-backgrounds`, `examples-tables*`, `multiple-features-reversed` pass. `C/plan/plan_nodes.dart:201–225` groups consecutive ancestors; random order can split a feature into several host groups. Test identity should use URI/row, never a group label. |
| Expressions and regex | Good common cases, incorrect edge cases (§3 R4). `cucumber_expressions` 20.1.0 `lib/src/expression_factory.dart:18–26` dispatches by Dart type. `C/expressions/step_expression.dart:42–49` executes a locally reconstructed tree. `C/runtime/test_case_assembler.dart:101–102` tests every definition, independent of Given/When/Then. |
| Custom parameters | Registration, preferential regexp matching, async transformers and World injection are useful. `C/glue/support_code_library.dart:209–291,343–369` validates inputs, emits undefined-parameter messages; result nullability is unsound (§4). |
| Tables and doc strings | Strong coverage including CCK's combined arguments, expression arguments and order. `C/runtime/test_case_runner.dart:351–385` sorts by `argumentIndex`. Typed entry/row/cell/table and media-specific conversion are valuable. Duplicate headers silently overwrite data. |
| Isolation | A new World and recursive map/list copy per attempt (`C/runtime/test_case_runner.dart:49–56,143–171`). Custom mutable objects retain identity; nested keys are stringified. The Flutter tree survives retries. |
| Hooks | `C/glue/support_code_library.dart:104–114` sorts by order then definition index and reverses both for after hooks. Run hooks are suite-local; BeforeAll failure suppresses cases, AfterAll normally runs. Step hooks fold into the step, as in JS. BeforeStep skip/pending and infrastructure cleanup need decisions. Ruby's `Around` is absent; optional parity. |
| Filtering | `C/filter/pickle_filter.dart:54–90`: tags AND any matching name AND line selection; includes feature/rule/scenario, scenario step and Examples/row locations. Native tags are a subset (`D/host.dart:148–164`); `@issue:42` and `@123` cannot be selected through that mapping. Use Cucumber expressions for full fidelity. |
| Status and dry run | Strict final pending/undefined/ambiguous/failed; explicit skip is neutral for run success. Dry run still creates the World and checks undefined/ambiguous; see `docs/design.md:630–653`. Returning `false` passed my consumer; assertions must throw. This is a normal Cucumber convention worth teaching. |
| Retry | FAILED only, fresh attempt ID, shared test case, final attempt decisive, `willBeRetried` present. CCK retry variants pass. JS follows this rule; Node's inspected implementation sets `willBeRetried: false`. Native test retries are a separate mechanism. |
| Attachments and errors | Text/bytes, logging, links and run-hook attachments work; CCK `attachments`, `global-hooks-attachments`, `stack-traces` pass under normalization. `C/world/context.dart:45–77`, `C/runtime/errors.dart:10–26` and `D/host.dart:213–229` preserve useful context for ordinary failures. Late attribution, multiple errors and Flutter rethrows are weaker. |
| Messages and reports | 35.0.0 metadata (`C/version.dart:7–11`), schema and references checked independently below. Summary, HTML and NDJSON available. `D/plugins.dart:97–138` has no Pretty/JUnit specification. Schema-valid streams can still be semantically wrong. |

### What the upstream sources actually establish

- [Cucumber documentation: state](https://github.com/cucumber/website/blob/3f7b04f/docs/cucumber/state.mdx#L12-L35) requires scenario independence. [Step hooks](https://github.com/cucumber/website/blob/3f7b04f/docs/cucumber/api.mdx#L437-L441) describe paired execution. These support keeping cleanup after failure. They do not specify every Dart cancellation or retry detail.
- [JS `test_case_runner.ts`](https://github.com/cucumber/cucumber-js/blob/d8b3ce7/src/runtime/test_case_runner.ts#L117-L122) clones World parameters; lines 204–277 implement retries; 361–365 only suppress the body for FAILED step hooks. [JVM `PickleStepTestStep.java:45–65`](https://github.com/cucumber/cucumber-jvm/blob/bd6c2a5/cucumber-core/src/main/java/io/cucumber/core/runner/PickleStepTestStep.java#L45-L65) propagates execution mode through before hooks into the body and separately runs after hooks. Prefer an explicit Dart skip contract over copying the JS conditional.
- [Ruby DSL:79–85](https://github.com/cucumber/cucumber-ruby/blob/238dbb2/lib/cucumber/glue/dsl.rb#L79-L85) provides Around and AfterStep. [Node `ExecutableTestCase.ts:73–82`](https://github.com/cucumber/cucumber-node/blob/aa8073d/src/runner/ExecutableTestCase.ts#L73-L82) explicitly awaits World creation and destruction. This is a good model for resource ownership even if Dart constructors stay synchronous. Node and JS are distinct comparisons.
- [CCK changelog](https://github.com/cucumber/compatibility-kit/blob/780ff56/CHANGELOG.md#L12-L24), [Messages schema](https://github.com/cucumber/messages/blob/49e3096/jsonschema/messages.schema.json), [HTML preparation](https://github.com/cucumber/html-formatter/blob/230c708f/Makefile) and [Tag Expressions](https://github.com/cucumber/tag-expressions/tree/e2eaf99c/dart) are the component references. The archived `cucumber/docs` points to `website`. Comparisons are source and fixture reviews, not executions of the four foreign runners.

## 3. Release-blocking runtime findings

Use a minimal `features/a.feature` containing `Feature: A`, ` Scenario: A`, `  Given count 1`, `  Then wait`. In `test/probe_test.dart` import `dart:async`, `package:cucumber/cucumber.dart` and `package:test/test.dart` (prefix one if using `skip`). Run `dart test -r expanded` with a fresh output directory. The following is the base for R1–R3:

```dart
void main() => cucumber(
  features: ['features/a.feature'],
  plugins: ['message:run.ndjson'],
  glue: [
    Given('count {int}', (int n) { expect(n, 1); }),
    Then('wait', () async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }),
  ],
);
```

### R1 · P0 · Host timeout produces a successful, incomplete run — reproduced

Set `scenarioTimeout: Timeout(const Duration(milliseconds: 150))` and make Given await a two-second delay. On Dart 3.14.0/test 1.34.0 the process exited 1 with `TimeoutException`. The final three envelopes were **testCaseStarted, testStepStarted, testRunFinished(success: true)**. There was no step or case finish. Independent reproduction through the public engine: start a case awaiting a `Completer`, call `finish()` before completing it, then release it. `finish()` returned true; the case threw `Bad state: The message bus is closed.`

`D/host.dart:54–77,97–106` delegates the deadline to the host, which can run teardown while the future is outstanding (`test_api` 0.7.16 `lib/src/backend/invoker.dart:340–353`). `C/plan/suite_plan.dart:295–331,333–379` tracks completed results only. `scenarioTimeout` scales the host budget by attempts; it enforces no individual attempt deadline.

Passing that timeout file alone to `dart run cucumber:merge` also returned **0**. `D/merge.dart:139,240–257` tests run boundaries and success flags, not inner completeness. `D/merge_command.dart:429–432,478–481` trusts that result.

**Change:** track active attempts before the first await. Give each a single terminal transition, reject new starts once finishing, allow bounded shutdown and fail any abandoned attempt with balanced terminal events before closing. Add a real engine deadline distinct from the outer host watchdog. A Dart future timing out does not cancel its work: revoke its right to emit, expose cooperative cancellation and avoid unbounded waits on fake time. Test host timeout, a never-completing future, retry plus timeout and finish racing start.

### R2 · P0 · Uncaught asynchronous errors can pass both gates — reproduced

In Given call `Timer.run(() => throw StateError('late'));` and return immediately. The next step waits 30 ms. Both steps passed, exit 0, run success true. The stacktrace attachment's `testStepId` equaled **Then's** ID. `C/runtime/user_code_runner.dart:50–75` sends a second error only to an optional handler; `C/runtime/test_case_runner.dart:177,248,430,461–471,646–682` uses the attempt's mutable current step and drops errors once inactive. Run-level hooks have no late handler. The attachment policy is partly documented (§5.8); wrong attribution and swallowed failures undermine native test expectations.

**Change:** capture immutable invocation identity in the zone. Fail the active attempt or run for unhandled errors, and forward errors after closure to the enclosing host error zone exactly once. Avoid mutating an already emitted step. Make the policy explicit for serial consumers. Test late throws both during the next step and after teardown, plus run-hook errors and a delayed attachment. Always await user work in examples.

### R3 · P0 · Explicit skip still executes the guarded operation — reproduced

Prepend `BeforeStep(() => skip('stop'))` (hide the test library's `skip`), replace Given with a synchronous marker-file write. The file existed after a skipped test, exit 0. `BeforeStep(() => pending())` also ran the body in a serial probe; the run failed afterward. `C/runtime/test_case_runner.dart:317–344` checks only FAILED before invoking the body. `C/exceptions.dart:18–24,39–41` promises to skip the rest. This is particularly dangerous for conditional steps with external effects.

**Change:** permit body execution only if all applicable guards passed; preserve paired AfterStep cleanup and expose the guard outcome there. Decide whether later guards should run after explicit skip. Add a side-effect counter test for each status and both hosts. This intentionally tightens the JS behavior.

### R4 · P0 · Rewritten regex selects a definition the original rejects — reproduced

```dart
final r = RegExp(r'^(a)\2$'); // Dart's non-Unicode mode
assert(!r.hasMatch('aa'));
// Feature: A / Scenario: A / Given aa
final definition = Given(r, (String s) { /* observed s == 'a' */ });
```

With `SuitePlan.create` and `SerialHost.run`, the case **passed**. For `a` followed by U+0002 native matching succeeded and the runner reported undefined. Separately `RegExp(r'^(?i:a)(b)$')` matched `Ab` on Dart 3.14.0, but its tree had zero children and the one-argument step failed. `C/expressions/tree_regexp.dart:78–120,138–170,405–415,453–454,557–607` adds capture groups, changes the interpretation of legacy numeric escapes and falls back to an empty shape for an unsupported group. `C/expressions/step_expression.dart:42–49` trusts that tree for execution.

**Change:** make the original RegExp authoritative for matching and values. Use extra instrumentation only for verified offsets; compare the matched span and all original captures, omit unavailable optional offsets or reject unsupported syntax at registration with a precise diagnostic. Add differential tests against native Dart across SDK floors, flags, optional groups, Unicode, modifiers, lookarounds and legacy escapes. Move the solution into Expressions so all Dart consumers benefit.

### R5 · P0 · Flutter can fail after Cucumber has already passed — reproduced

Use `cucumberWidgets` and replace Given with `(FlutterWorld w, int n) { Timer(const Duration(days: 1), () {}); }`; make Then synchronous. `flutter test` exited 1, “A Timer is still pending even after the widget tree was disposed”, `binding.dart:2657`. NDJSON finished true. `F/widget_suite.dart:97–108` wraps the scenario body; `F/flutter_world.dart`'s `throwTakenException` checks `takeException()` only when `C/runtime/test_case_runner.dart:107–111` reaches the end of user code. Flutter's post-body checks run later (`flutter_test` 3.50.0 `lib/src/binding.dart:2207,2638–2657`). A taken exception is thrown from the adapter, potentially losing its framework stack. A callback that throws bypasses the check.

**Change:** distinguish Cucumber outcomes from native test outcomes. Prototype reconciliation using supported host result events, including teardown and framework errors, keyed by file and test identity. Where no in-process signal exists, provide a CI finalizer consuming machine results and require both signals for success. Do not claim that a body-level plugin can certify the widget lifecycle. Keep `testWidgets`; copying private binding internals is too expensive. Include pending timers, leaked tickers, framework error plus thrown error and failing `addTearDown` in acceptance tests.

## 4. Other defects and behavioral gaps

| ID / severity | Evidence and reproduction | Recommendation and regression test |
|---|---|---|
| R6 P1 · plugin failures bypass cleanup | **Reproduced.** First plugin `CallbackPlugin((e) { if (e.testCaseStarted != null) throw StateError('write'); })`, second `CollectingPlugin()`, plus `AfterAll` setting a flag. `SerialHost.run` threw; no AfterAll, no terminal envelope, collector open. With `onClose: () => throw StateError('close')` only, collector saw finish but was never closed. `C/plan/suite_plan.dart:261–285,319–327,359–375,401–407`, `C/runtime/message_bus.dart:55–68`. | Guarantee finalization in `finally`, isolate broken listeners, close every plugin and retain first and secondary failures with stacks. Inject faults at start, emit, flush and close. The CCK infrastructure exclusion is not evidence that this path works. |
| R7 P1 · Flutter retry contamination | **Reproduced, documented** (`docs/guide/flutter.md:203–220`). `retry: 1`; attempt 0 pumps `Text('dirty', textDirection: TextDirection.ltr)` then throws. Attempt 1 runs `expect(find.text('dirty'), findsNothing)` and finds one widget. The attempt loop in `C/runtime/test_case_runner.dart:114–136` is inside one `testWidgets`. | Disable automatic widget retries by default even when inherited from a common profile, or require an explicit reset contract. Unmounting and pumping alone cannot reset plugins, pending timers or binding state. A real fresh test invocation is the strongest isolation. |
| R8 P1 · conflicting report inputs silently coalesce | **Reproduced.** Run two separate suites with URI `features/a.feature`, identical structure and different scenario names (`late`, `badreturn`). `dart run cucumber:merge late.ndjson badreturn.ndjson --plugin=message:conflict.ndjson` produced two starts, one pickle named `late`, success true. `C/runtime/ids.dart:99–104` keys source IDs by URI; `D/merge.dart:90–102,161–180` takes first static value. Same-run assumption is documented; CLI accepts conflicting inputs. | Verify source content and static payload equality before deduplication. Reject mismatches naming both inputs, or namespace by package and rewrite the entire reference graph. Include revision, package, run, shard and protocol in a manifest. Test monorepos with identical relative paths. |
| R9 P1 · stale and incomplete parts | **Reproduced:** set `CUCUMBER_RUN_ID=repeat` in `packages/cucumber/fixtures/merge`, run `dart test -j 3` twice. Eight case starts became sixteen. `D/report_merging.dart:29–36,225–256,309–327,346–365`. PID reuse is a risk; Flutter falls back to a hash of `FONTCONFIG_FILE`. **Source:** empty inputs can be omitted (`D/merge_command.dart:406–409`), last unterminated line discarded (`D/report_merging.dart:386–399`); hour-based pruning has no active-run lease. | Use a unique invocation ID, distinct attempt directories and explicit shard set. Add strict final merge with expected count, completion marker, size, revision and lifecycle validation. Keep tolerant live preview separate. Never delete an active run solely on age. |
| R10 P1 · null transformer result violates declared type | **Reproduced.** `ParameterType<int>('x', 'a', (String x) => null)` and `Given('{x}', (int? n) { ... })` on `Given a` passed and ran the body. `C/runtime/test_case_runner.dart:405` bypasses the type witness on null; `C/glue/glue.dart:262–269` promises `T` or `Future<T>`. | Check `witness.accepts(value)` for user results including null. Distinguish a missing optional capture from a transformer returning null; support `ParameterType<int?>` deliberately. Make capture nullability explicit in the API. |
| R11 P1 · table data loss | **Reproduced.** `DataTable([['n','n'],['1','2']]).asMaps<String,String>()` returned `[{n: 2}]`. `C/data/data_table.dart:97–107` and `C/data/table_converter.dart:84–95` use map literals; `asMap` already rejects duplicate keys at lines 119–127. | Check uniqueness after conversion/replacement, report both column indices, test duplicate string and converted headers, document strict policy. This is a Dart safety recommendation, not a universal CCK requirement. |
| R12 P1 · factory failure lacks an attributable result | **Reproduced.** Empty scenario, no hooks, throwing `world:` factory: `success: false`, zero step results. `C/runtime/test_case_runner.dart:165–194,238–248` records a private outcome; the exception cannot be recovered from those steps. With steps the first is blamed. Dry run also invoked a throwing factory and exited 1, as designed. | Preserve a case-level setup failure in results and emit a protocol-valid diagnostic with the original stack. Avoid user factories during validation-only runs, or explicitly separate validation from simulated execution. |
| R13 P1 · shared state through parameters | **Source.** `C/runtime/test_case_runner.dart:49–56`, `D/options.dart:49–73` copy JSON-like containers only, retain mutable leaves and stringify keys. A `Set` in `worldParameters` is shared by attempts; keys `1` and `'1'` collide. `D/options.dart:142–159` prints parameters. | Validate a JSON-compatible tree with string keys and finite numbers, reject cycles and unsupported values with paths; put live objects in the factory. Redact values in diagnostics. Test retry mutation and invalid YAML/code values. |
| R14 P2 · diagnostics and multiple faults | **Source.** `C/runtime/test_case_runner.dart:569–589` retains only the worst step-hook outcome, first on ties; `C/runtime/user_code_runner.dart:59–66` uses an empty timeout stack. `D/host.dart:213–229` correctly rethrows the first failed step with its stack. | Preserve secondary faults as associated diagnostics, capture a useful invocation/source frame on timeout, verify normalized user frames separately from CCK. |
| R15 P1 · native retry reverses the verdict | **Reproduced.** Add `@Retry(1)` before `library;`, define `var first = true;` and throw only on the first Given invocation. `dart test` 1.34.0 exited 0 (one flaky); Messages had two different cases with `attempt: 0` and run success false. `--no-retry` exited 1. `D/host.dart:146` leaves native retry unspecified; `C/plan/suite_plan.dart:319` retains the first failure. | Explicitly set `retry: 0` in native declarations where supported, test inherited file/group/config retries in both adapters and make engine retry the only retry policy for these cases. Document CLI `--no-retry` semantics. |

## 5. Dart and Flutter API review

### Consumer experience today

These examples illustrate the existing surface. The smoke tests used a one-feature integer step, `expect`, and the Flutter `Text`/finder equivalent. The following larger examples show how I would use it in an application.

```dart
import 'package:cucumber/cucumber.dart' as bdd;
import 'package:test/test.dart';

final class Cart extends bdd.World {
  int count = 0;
}

void main() => bdd.cucumber(
  world: Cart.new,
  features: ['features/cart.feature'],
  tags: '@smoke and not @wip',
  plugins: ['message:build/cart.ndjson', 'summary'],
  glue: [
    bdd.Given('I have {int} items', (Cart cart, int n) { cart.count = n; }),
    bdd.When('I add an item', (Cart cart) { cart.count++; }),
    bdd.Then('I have {int} in my cart', (Cart cart, int n) {
      expect(cart.count, n);
    }),
    bdd.After((Cart cart, bdd.Scenario s) {
      if (s.isFailed) cart.log('count=${cart.count}');
    }),
  ],
);
```

```dart
import 'package:cucumber_flutter/cucumber_flutter.dart' as bdd;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() => bdd.cucumberWidgets(
  features: ['features/widget.feature'],
  glue: [
    bdd.Given('the label is {string}', (bdd.FlutterWorld w, String label) async {
      await w.tester.pumpWidget(Text(label, textDirection: TextDirection.ltr));
    }),
    bdd.Then('I see {string}', (bdd.FlutterWorld w, String label) {
      expect(find.text(label), findsOneWidget);
    }),
  ],
);
```

Both examples above compiled and passed against corresponding feature files in the independent Git consumers. The explicit list is easy to split with spreads, easy to navigate, and works without discovery magic. The World can be an ordinary application type. The useful default is one small declaration with named parameters. Preserve that path. A prefix is particularly helpful in Flutter, where common framework names such as `Step` can collide.

### What I would freeze, change or keep experimental

Following [Effective Dart: Design](https://dart.dev/effective-dart/design) and [Usage](https://dart.dev/effective-dart/usage), favor meaningful named constructors, typed callbacks, explicit asynchronous contracts and narrowly exported interfaces. `Given`, `When`, `Then`, `Before` and `After` are legitimate UpperCamelCase value constructors. Changing capitalization solely to resemble another DSL would add migration cost. Keep `FutureOr<void>` where synchronous work is common and `Future<void>` where completion matters; synchronous `void` suite declaration is correct for `group`. Proposed syntax below is illustrative, **not available today**.

| Priority / surface | Before → proposed after | Reason |
|---|---|---|
| P1 · matching and callback shapes | `Given(42, (x) { ... })` → `steps.given1<int>('count {int}', (cart, n) { cart.count = n; })` on `Steps<Cart>`; `Given(RegExp(...), fn)` → `steps.givenRegex1<String>(pattern, fn)` | `C/glue/glue.dart:30–80` accepts `Object` and `Function`. No contextual parameter inference, even a number compiles as an expression. Offer typed common arities and a clearly marked dynamic escape hatch. Prototype the spelling with users before committing to method families. A string still requires runtime expression validation. |
| P1 · hook injection | `Before((Object x) { ... })` → `steps.before((context) { context.world; context.scenario; })` | At `C/glue/support_code_library.dart:491–507` broad single arguments prefer World. `BeforeStep` needs a typed step context, run hooks a run context. Avoid inferring user intent from parameter count. Preserve zero-argument convenience. |
| P1 · typed suite versus overrides | `CucumberSuite<Cart>(CucumberOptions(world: Other.new, glue: g))` → `CucumberSuite(world: Cart.new, glue: g, options: options)` | Current `Object Function()?` allows mismatches until `D/suite.dart:125–156`; `glue` can be absent, `SuitePlan.create<W>` defaults to `DefaultWorld` even with an explicit W. Require a factory for a custom typed suite, provide a distinct default-world constructor, keep profile overrides independent of W. |
| P1 · custom capture types | `ParameterType<int>('n', r'\d+', (String s) => null)` → `ParameterType<int>.single('n', r'\d+', int.parse)`; `ParameterType<T>(..., Function)` → `.captures(..., (List<String?> groups) => ...)` | Contextual `FutureOr<T> Function(String)` for a mandatory capture enforces the return contract. Optional groups can supply null even though the loader checks acceptance of `String` only. Keep World-aware transformation explicit. |
| P1 · host naming collision | `import 'package:test/test.dart';` plus unprefixed `skip('offline')` → today `bdd.skip('offline')`; proposed `skipScenario('offline')` | **Reproduced `ambiguous_import`** with test 1.34.0; its `CHANGELOG.md:3–4` adds `skip`. Do not let a host skip bypass Cucumber cleanup. Consider `pending` alongside `skipScenario` and keep the exception classes catchable. |
| P1 · reporting | `plugins: ['message:x.ndjson']` versus `plugins: [NdjsonPlugin('x.ndjson')]` → `reports: [Report.messages('x.ndjson')], plugins: [observer]` | `D/plugins.dart:97–138`: only strings participate in automatic merging, object instances can overwrite a common file and survive configuration replacement. Use the same typed report description for code and parsed configuration, explicit `perSuite` if requested, `List<Plugin>` for custom observers. |
| P1 · deadlines and retries | `scenarioTimeout: Timeout(t), retry: 2` → `attemptTimeout: t, testTimeout: Timeout(total), retries: 2` | Separate engine duration from native budget; preserve `Timeout.none` and factors only at the host edge. Expose a typed widget retry/reset policy. |
| P1 · async plugins | `CallbackPlugin((e) async { await save(e); })` → `AsyncPlugin(onMessage: save)` or `BufferedPlugin(writeBatch: saveAll)` | `C/runtime/plugin.dart:7–13,40–52` accepts a `void` callback; Dart permits async closures there and discards the future. Specify synchronous observers separately; guarantee ordered, bounded delivery and awaited flush for async writers. Do not add an unconditional await per envelope. |
| P2 · filters and precedence | `order: 'random:42', names: ['^buy']` → `order: RandomOrder(42), names: [RegExp('^buy')]`; `a.merge(b)` → `a.applyOverrides(b)` with `resolved.explain()` | Reuse `C/filter/pickle_order.dart:4–33` at the host boundary. `D/configuration.dart:96–147` has code < YAML < env, AND tags, recursive parameter merging, replacement lists and retained plugin instances. Show provenance without secrets; reserve strings for config files and environment. |
| P2 · resource lifecycle | `world: Cart.new, glue: [Before(open), After(close)]` → `world: WorldFactory(create: openCart, dispose: (cart) => cart.close())` | A typed asynchronous lifecycle with guaranteed disposal handles pooled clients and partial failures. Keep the simple constructor route, avoid a dependency injection container. |
| P2 · attachments | `attach(Object, mediaType: ...)` / `attachFile(path)` → `context.attachText(text)` / `context.attachBytes(bytes, mediaType: ...)` / `await context.attachFile(file)` | `C/world/context.dart:61–83`, `D/attachments.dart:26–28`: runtime type errors and synchronous whole-file reads. Keep explicit World methods, limit size, permit external artifact links, document fake-async I/O and retention. |
| P2 · engine exports | `plan.library.stepDefinitions` or `MessageBus.addPlugin(p)` → `plan.definitions` returning read-only `DefinitionInfo` and `SuitePlan.create(plugins: [p])` | `packages/cucumber_core/lib/engine.dart` exports concrete mechanics including `SupportCodeLibrary` whose public fields use unexported types (`C/glue/support_code_library.dart:61–102`). Keep `TestHost`, sources, nodes, options, results, platform and IDs only where consumers need them. Isolate advanced mutable internals in an explicitly experimental library. |
| P2 · result history | `result.steps` → `result.finalAttempt.steps`, `result.attempts.first.error` | `C/runtime/results.dart:53–90` exposes a count and final results only. Make history opt-in to control memory, or document a stable Query recipe to find recovered failures. |
| P2 · independent components | `Query().findLineageBy(Object)` → add `query.lineageForPickle(pickle)` if upstream agrees; resolving CCK paths manually → `await kit.samples()` | `packages/cucumber_query/lib/src/query.dart:59,348,573` accepts heterogeneous Messages; `lineage.dart:97–156` has a useful typed reducer. Prioritize upstream API parity. `packages/cucumber_compatibility_kit/lib/cucumber_compatibility_kit.dart` primarily exposes a version constant. A sample locator would remove path boilerplate. |

**Cost of the current approach.** `C/glue/function_shapes.g.dart:5–16` caps arity at 12. `minimumArity` (`support_code_library.dart:21–25`) takes the first callable shape, so optional positional arguments can be omitted unexpectedly; required named parameters do not fit. `Function.apply` and inferred multiline layouts defer some errors until execution. A callback returning `false` is valid; a typed `void` callback alone cannot prohibit Dart's return-value erasure. Document that, add analyzer guidance for unawaited work and preserve rich `GlueException` aggregation. Avoid a Cartesian product of arities, hook variants and World overloads. Test two prototypes on real application glue before choosing one.

**Other public contracts reviewed.** Keep immutable table accessors, `diff`, `DocString.convert<T>()`, `DataTableType.entry/row/cell/table`, `Scenario`, `Step`, `TestRun`, `SourceReference`, `Status`, `CollectingPlugin`, `formatSummaryOf` and `detectCiEnvironment(env, readFile: ...)`. They have recognizable responsibilities. Clarify that `Scenario.id` is a pickle ID, `attempt` starts at zero, `isFailed` is narrower than `status.isFailedish`, and ambient helpers depend on a live zone. Preserve `formatSummary(Query)` for indexed consumers, `ReportPart`/`mergeReportParts` for offline hosts, and `hosting.dart` as an explicitly versioned adapter contract. `cucumber_flutter.dart` hides the Dart entry points but re-exports virtually everything else; review additions as Flutter API changes too. Adding variants to exported sealed nodes or enums can break exhaustive switches. Stable releases need API diffs and compiled consumer examples for each library.

## 6. Architecture, integration and scale

### Package boundaries

| Layer | Verdict |
|---|---|
| `cucumber_core` | Keep host-independent. `pubspec.yaml:19–29` has no runtime `test`, Flutter or I/O dependency. `C/plan/suite_plan.dart:107–202` eagerly compiles and selects, with platform, ID and plugin seams. Good testability. Split lifecycle coordination from immutable compiled input internally. Keep a single public scenario execution path. |
| `cucumber` | Keep native declaration, outcome mapping, VM configuration, discovery and CLI here initially. `D/suite.dart:119–177` currently couples the reusable declarer to the filesystem, environment, package-root detection and report implementation. Extract a source-based entry point within the existing package before creating more packages. |
| `cucumber_flutter` | Strong economy of code: one adapter and World, native binding. `pubspec.yaml:18–34` pulls in all of `cucumber`, including Query, HTML, globbing, YAML, CLI args and test constraints. This matters for solving, portability and asset deployment; it does not imply that a production Flutter app ships all test dependencies. Keep it a dev dependency. |
| Shared ports | Query and CI depend on Messages, CCK supplies fixtures. No runner dependency should flow back into any of them. The order in `C/status.dart:8–40` and `packages/cucumber_query/lib/src/query.dart:6–13` should be cross-tested. Keep versioned upstream data checks. Extract Pretty independently against Messages/Query. |

**P1 design:** keep explicit `SuitePlan`/host separation. Introduce a thin native registration API taking preloaded `FeatureSource` values and a platform/report sink, e.g. `cucumberWidgets(sources: sources, glue: glue)` instead of requiring `features: ['features']`. Separate `SuiteDefinition<W>` from a single-use `RunSession` if independent runs become common. Avoid another package until two hosts actually need a boundary that cannot import VM-only dependencies. If that occurs, move shared `package:test` registration into a portable adapter, leave VM discovery/reporting in `cucumber`, and let Flutter depend on the adapter. Keep CLI concerns out of core.

**P2 design:** eliminate the duplicated option forwarding in `D/suite.dart` and `F/widget_suite.dart:25–56` by sharing a typed options object with identical defaults. Keep a short top-level call. Replace the single `afterUserCode` escape hatch with explicit boundaries only where a second use case warrants it. A post-body callback cannot observe an outer host failure. The most expensive duplication today is semantic: the local regex parser, built-ins and parameter registry partly reimplement Expressions. Fund one shared implementation first.

### Host behavior

- **Dart and IDEs:** synchronous grouping and one native test per pickle are excellent choices. I ran `dart test -r json --tags one` on the consumer. The group pointed to `features/a.feature:1:1` and test to `:3:2`. Tests in `packages/cucumber/test/end_to_end_test.dart:78–98` also assert locations. Filtering by `--name` worked. This validates the reporter protocol; I did not operate an IDE debugger or verify editor navigation extensions. Native tags, native randomization and retries are additional host behavior. BeforeAll is per declared suite, not once per CI workflow.
- **Flutter:** `testWidgets` supplies the actual tester. `F/flutter_world.dart:7–24,45–78` stores it in the zone and delegates to an ambient World. Test-run hooks are outside that zone. `testWidgets` lacks the group API's location parameter, so leaf navigation stops in Dart (`packages/cucumber_flutter/test/end_to_end_test.dart:91`). Keep the feature line in diagnostics; request upstream location support. The definition timer uses fake time and cannot unblock a step awaiting a future without pumping. Use a real outer watchdog. Avoid advising arbitrary `runAsync` around every step.
- **Monorepos:** `D/suite.dart:139,178–186` searches upward from `Directory.current` for a pubspec. Workspace root and declaring package can differ. `D/discovery.dart:105–148,170–182` uses synchronous glob/list/read, follows directory links and normalizes relative URIs. Missing explicit paths throw, unmatched globs can select nothing. Provide an explicit root/source URI, deterministic symlink policy and optional fail-on-empty with separate discovered, selected and executed counts. Preserve intentional host filtering.
- **Web and devices:** `dart compile js` and `flutter test --platform chrome` on the independent consumers both failed at `D/platform.dart:1` (`dart:ffi`/`Abi`). Several other host imports use `dart:io`. A conditional CPU implementation alone will not supply files or writable report paths. For device tests, initialize `IntegrationTestWidgetsFlutterBinding` in the app, preload declared assets **before** synchronous registration and transmit Messages to a host sink. `Directory.current`, the pubspec, package config and HTML template files cannot be assumed available on a device. A passing widget suite is insufficient evidence of device support. Treat native mobile and browser support as separate planned capabilities.
- **CI and privacy:** `D/platform.dart` delegates environment mapping to `packages/cucumber_ci_environment/lib/src/detect_ci_environment.dart:29–69`, including injectable file reads. Require artifact access/expiry policy for CI links, source text, logs, screenshots and attachments. Keep large binaries out of report streams where practical. Do not print arbitrary world parameters.

### Performance

Ran `dart run benchmark/benchmark.dart --features 100 --repeat 2` in `packages/cucumber` on Windows x64, Dart 3.14.0. This was a development machine running other audit workloads. Use these as orientation, not budgets. 100 files, 1,000 pickles, 3,600 steps, 200 definitions, six hooks, 16,515 envelopes, 6.4 MB NDJSON:

| Phase | Median |
|---|---:|
| Discover/read, parse, load glue | 19.7 / 52.2 / 50.0 ms |
| Plan creation / serial run / serial with NDJSON | 99.1 / 361.4 / 501.4 ms |
| Parse NDJSON / merge / HTML / summary | 40.5 / 282.6 / 186.6 / 24.0 ms |
| Native one-scenario baseline / suite / suite with reports | 2.89 / 4.11 / 4.52 s |
| JSON reporter, loaded / finished | 3.89 / 6.11 s |

`C/runtime/test_case_assembler.dart:101–102` scans definitions for every step: up to 720,000 comparisons in that suite. Cache immutable match plans by library and text if profiling warrants it; never cache transformed objects, World or hook decisions across attempts. Plan creation buffers source/AST/pickles before filtering, `SuitePlan` keeps results, Query indexes events, `D/report_merging.dart:303–327,386–400` reads full parts, `D/merge.dart:105–137` also materializes JSON. Automatic merging at every close can process roughly 1+2+…+N parts under a lock for N equal suites finishing sequentially. `D/buffered_sink.dart:12–31` reduces writes but does not bound that peak. Measure peak RSS, latency and lock contention with 1/10/100 workers and multi-MB attachments. Offer once-at-end CI merging and stream completed parts where feasible. No measured memory ceiling is claimed.

In a separate synthetic probe, ten serial plans of 100 one-step cases each were retained with `CollectingPlugin`, merged and summarized. `ProcessInfo.currentRss` immediately after collection was 329 MiB without attachments versus 397 MiB with 32 KiB attached per case; after merge 345 versus 391 MiB. Peaks were 503 and 521 MiB including JIT startup. These are individual process observations, sensitive to GC and compilation, not an estimate of memory per case or a leak diagnosis.

## 7. Missing capabilities and test strategy

1. **Correctness gates:** every completed stream must have one run boundary pair, valid causal references, balanced attempts/steps/hooks and a final status consistent with execution. Also check expected suite/shard cardinality and native exit status. A schema test alone accepted the timeout stream. Exercise `finish()` twice, finish before start, concurrent run/finish, filtered-out plans, plugin exceptions, interrupted writes, empty files and mixed revisions.
2. **Conformance:** `packages/cucumber_core/test/compatibility/cck.dart:140–170,292+` deliberately normalizes meta, clocks, durations, source references, error details and snippet code and checks partial order. This is sensible for cross-language comparison. Add Dart-specific assertions for those fields, compile generated snippets and check stack locations against a real consumer. Keep an explicit skip ledger. Add Markdown at Gherkin level. For `test-run-exception`, inject an engine dependency that fails immediately after run start; avoid a public fake-driver switch.
3. **API tests:** compile valid and invalid third-party examples with strict inference, casts and raw types. Cover `skip` import ambiguity, nullable alternatives, explicit custom W without a factory, duplicate headers, named/optional parameters and arity 12/13. Test custom asynchronous plugin ordering and shutdown. Compare generated public API signatures on every change.
4. **Native hosts:** cross product of host timeout, per-definition timeout, retry, test-level retry, framework error, fake timers and native teardown. Add tests with two entry points, overlapping tags, mixed ordinary/widget suites, IDE JSON and sharding. Confirm short-lived and long-running CI executions and canceled shards. Avoid relying on private `test_api` or Flutter internals.
5. **Coverage evidence:** `dart test --coverage=build/cov` then `dart run coverage:format_coverage --lcov --in=build/cov --out=build/core.info --report-on=lib` in core yielded **2,057/2,315 lines (88.9%)** for reported files; `tree_regexp.dart` 278/299, `test_case_runner.dart` 312/340, `user_code_runner.dart` 19/21. These highly covered paths still produced R1–R4. No branch, mutation or aggregate Flutter coverage claim.

## 8. Publication and adoption

**P0 distribution blocker, reproduced.** `dart pub publish --dry-run` on main returned 0 for `cucumber_core`, `cucumber_ci_environment`, `cucumber_query`, `cucumber_compatibility_kit`. The three ports have `publish_to: none`; upstream ownership, package names and real hosted resolution remain prerequisites. Core's unpublished CCK dev dependency makes standalone source development different from downstream runtime consumption. `cucumber` returned 65 for the Git HTML dependency, `cucumber_flutter` 65 for its path dependency. Branch core warned about Git `cucumber_tag_expressions` and is marked private. See each `packages/<name>/pubspec.yaml`, especially `cucumber:8–43`, `cucumber_flutter:8–34`, `cucumber_core:8–29`. Workspace dry runs cannot prove pub.dev will accept a package.

**Consumer evidence:** separate non-workspace Dart and Flutter projects used Git `file:` URLs to a clean clone at the full main SHA with the appropriate `path: packages/...`. Both naïve `pub get` commands exited 69, naming missing hosted `cucumber_query`. Both smoke suites passed with root `dependency_overrides` mapping core, CI and Query to the same Git SHA and Flutter additionally mapping `cucumber`. This establishes a contributor workaround. It does not validate hosted install, remote authentication or normal transitive resolution. Document the exact overrides until publication. Do not assume dependency overrides in a dependency apply to a consuming app.

**Recommended sequencing:** agree coordinated namespace and maintenance ownership with upstream; publish the shared ports through their own projects; ship hosted Tag Expressions and prepared HTML artifacts; switch each runtime edge to hosted constraints; publish an experimental core only once its API has been narrowed; then the Dart host and Flutter adapter. Keep CCK on a development-only edge. Validate `pub downgrade`, latest compatible and locked consumer graphs separately. Add release provenance, asset/license verification, changelogs, support windows, deprecation rules, CI ownership and upstream issue routing. Verified publisher status of the three existing components does not confer runner recognition.

## 9. Independent validation ledger

Windows 11 x64. Fresh clones without generated package configuration; a distinct empty `PUB_CACHE` for the primary Dart 3.14.0 run. Other lanes resolved fresh workspaces with the machine cache. SDK release manifests at audit time identified Dart 3.14.5 and Flutter 3.50.4 as stable; installed versions were 3.14.0 and 3.50.0. Do not infer Unix behavior from these runs.

| `main` lane | Resolution, analysis, format | Test outcome |
|---|---|---|
| Dart 3.8.0 / test 1.31.0 | get OK, `analyze --fatal-infos` clean; formatting failed on `packages/cucumber/benchmark/src/phases.dart` | core 223 pass / 2 skip, host 342 / 3, Query 525 / 0, CI 46 / 0 |
| Dart 3.12.0 (CI pin) | get OK, analysis clean; same formatting failure | hosted CCK targeted run +48 ~2 including harness test |
| Dart 3.14.0 / test 1.34.0 | clean-cache get OK, analysis clean; format failed on `packages/cucumber/test/report_merging_test.dart` and `packages/cucumber_core/test/glue/support_code_library_test.dart` | same full counts as 3.8.0 |
| Dart 3.14.5 / test 1.34.0 | get OK, analysis clean; same two formatting failures | same full counts; also repeated R4 and serial lifecycle probes |
| Flutter 3.44.0 / Dart 3.12.0 / test 1.31.0 | get OK, analysis clean | **23/23** on the declared floor, SDK tag `559ffa3f75` |
| Flutter 3.50.0 / test 1.32.0 | `flutter pub get` OK, `dart analyze --fatal-infos` clean | **22 passed, 1 failed**: `packages/cucumber_flutter/test/analysis_options_test.dart:6–23`. Flutter added `- build/**` to the scratch copy (`flutter_tools/lib/src/migrations/analysis_options_migration.dart:54`). Widget behavior tests passed. |
| Flutter 3.50.4 / Dart 3.14.4 / test 1.32.0 | get OK, analysis clean | **22 passed, 1 failed**, same migration and comparison; SDK tag `fd84ba6db8` |

**Branch checks:** Dart 3.14.0 resolved test 1.34.0; core +159 ~2, hosted CCK +48 ~2, Flutter 3.50.0 analysis clean and **23/23** on both Flutter 3.50.0 and 3.50.4. Core test count changed because the old parser suite moved out. Branch format check reported the two current test files plus `phases.dart`. Branch checks were targeted. CI `.github/workflows/test.yaml:25–45,86` labels pinned versions as latest/stable. Add real stable jobs alongside floor and reproducible pins. Enforce format with one specified SDK and resolve drift across versions intentionally. This audit did not run GitHub Actions.

**Integration boundary:** a separate Git consumer added `integration_test` from the SDK, called `IntegrationTestWidgetsFlutterBinding.ensureInitialized()` before `cucumberWidgets`, and passed one `flutter test` on the host with a warning that the integration plugin was absent. `flutter build bundle --no-pub --target test/binding_test.dart` succeeded. No `.feature`, `.mustache` or pubspec file appeared in its default `build/flutter_assets`. This tests compilation and the host binding only. No Android emulator, iOS simulator, physical device, desktop app or native instrumentation run was performed.

**P1 · lowest dependency graph, reproduced:** on Dart 3.14.5 `dart pub downgrade` resolved and analysis passed. Both targeted CCK harnesses failed **before loading tests** because `frontend_server_client` 3.2.0 attempted to run the missing `bin/snapshots/frontend_server.dart.snapshot`. `dart pub upgrade frontend_server_client` changed exactly one package to 4.2.0; both harnesses then passed (+53 ~2 and +48 ~2). The client's 4.0.0 changelog documents the SDK layout and AOT transition. This is a transitive test-tool floor problem, distinct from the passing Dart 3.8.0 minimum-SDK lane. Report the lower bound upstream to `package:test`, retain a downgrade job and document a narrow temporary test-tool constraint if needed. Avoid a permanent dependency on the compiler client in the engine.

**CCK:** both `packages/cucumber_core/test/compatibility/compatibility_test.dart` and `packages/cucumber/test/compatibility_host_test.dart` passed **47/49 samples** with 31.0.0. The host suite's third skip was its intentional native skip scenario. `tool/sync.dart --check` confirmed 164 CCK files. In another main clone I replaced only the scratch kit's `features/` with `package/features` from npm 31.0.2. Both harnesses again passed 47/49. The two skips are `markdown` (missing parser feature) and `test-run-exception` (fake driver's `--error`, no injection seam in that harness). All 49 pinned reference streams declare **34.2.1**; the runner emits **35.0.0**. Cross-version compatibility is measured on normalized content. It does not prove all fields of Messages 35.

**Independent stream checks:** Python `jsonschema.Draft202012Validator` with upstream `messages/jsonschema/messages.schema.json` at `49e3096`, plus recursive duplicate `id` and prior `…Id`/`…Ids` checks excluding `workerId`, found zero errors in 47 hosted outputs (1,492 envelopes) on 3.14.0 and again on 3.14.5. The 31.0.2 scratch run's outputs and parts also passed (94 files including copies). The checks do not validate every possible envelope or causality rule; compare the timeout counterexample. No direct external formatter UI inspection was performed.

**Parallel and shards:** in `packages/cucumber/fixtures/merge`, `dart test -j 3` yielded eight cases. On latest main and separately on the branch, used distinct `CUCUMBER_RUN_ID`s and `--total-shards 2 --shard-index 0` and `1` with concurrency 3. Five and three scenarios passed. Merged the two part directories via `dart run cucumber:merge ... --plugin=message:build/shards.ndjson --plugin=html:build/shards.html`: three suite-ID disambiguation notes, 76 envelopes, 8/8 case and 9/9 step starts/finishes, success true and no schema/reference errors. The repository end-to-end tests also decode embedded HTML messages (`packages/cucumber/test/end_to_end_test.dart:630–687`). These are local processes, not distributed machines.

**Upstream libraries:** Query 525 and CI 46 reproduced. Sync checks verified 520 files at `16.1.1+08bf6f0` and 48 at `15.0.0`. Upstream [Query](https://github.com/cucumber/query/blob/672e6f9/javascript/src/Query.ts#L67-L104) was 16.4.0 (16.3 updated Messages support); [CI Environment](https://github.com/cucumber/ci-environment/blob/bf238e2/javascript/src/detectCiEnvironment.ts#L16-L46) was 15.1.0. The Query indexing and CI remote credential stripping have direct Dart counterparts. A version gap alone does not establish missing behavior.

**Historical counts that changed:** checked out the exact dependency commits and ran their Dart suites separately. Tag Expressions **72** passed, not the historical 66. HTML Formatter initially **3 passed / 12 failed** because generated assets are absent from Git. Ran `npm ci` and `npm run build` in `javascript`, copied the five Makefile assets into `dart/assets`, then **15/15** passed. The earlier 61 is not the test inventory at this commit. Four runner-bundled files were byte-identical and `index.mustache` differed only at line endings. `D/html_report.dart:7–18` explicitly supplies bundled assets, explaining why runner HTML works on a clean install. Add a repeatable provenance check until a hosted archive owns those assets.

### Reproduction outline

Run in fresh clones, retaining separate output paths per lane. On Windows use the chosen SDK's `bin` first on PATH so subprocesses use the same SDK. Repeat each command from the stated directory.

```text
root                                 dart pub get
root                                 dart analyze --fatal-infos
root                                 dart format --output=none --set-exit-if-changed .
packages/{cucumber_core,cucumber,
  cucumber_query,cucumber_ci_environment}  dart test -r expanded   (each separately)
packages/cucumber_flutter            flutter pub get
packages/cucumber_flutter            dart analyze --fatal-infos
packages/cucumber_flutter            flutter test -r expanded
each of the three local ports        dart run tool/sync.dart --check
each package                         dart pub publish --dry-run
packages/cucumber                    dart run benchmark/benchmark.dart --features 100 --repeat 2
```

## 10. Remediation roadmap and maintenance decision

| Order | Work and acceptance gate |
|---|---|
| **1 · P0, before trusting reports** | Land failing minimal tests for R1–R5. Require every started execution to terminate, host/engine failures to be visible, no side effects after a guard stops execution, no swallowed async error and no match against a rejected native regexp. Gate CI on native status as well as validated output. |
| **2 · P1, before API freeze** | Specify lifecycle states and failure precedence; fix R6–R15. Test active/abandoned attempts, duplicate inputs, cleanup after failed initialization, conflicting retries, parameter nullability and Flutter teardown. Split the Flutter migration fix from the tag dependency. Restore green floor/stable checks. |
| **3 · P1, design review with consumers** | Prototype typed registration and a smaller host API. Port one small Flutter app and one multi-package suite. Compare analyzer failures, completion suggestions, step navigation, startup and lines of glue. Publish a compatibility policy for engine extensions separately from step authors. |
| **4 · P0 distribution / P1 adoption** | Complete hosted dependency sequence (§8), run clean no-override consumers, publish the skip ledger and version matrix, agree governance and maintenance with Cucumber. Require a documented release/rollback owner for shared changes. |
| **5 · P2/P3, scoped expansion** | Add portable asset-backed execution and real device CI if in scope, Markdown, larger contention/memory tests, improved rerun diagnostics, Pretty and optional editor tooling. Avoid blocking a clearly scoped VM/widget release on every future platform. |

**Bottom line:** the execution model and developer workflow already look like a plausible canonical implementation. The stability promise should cover a much smaller set of APIs, and it should be backed by adversarial tests where the native framework and the engine disagree. The next milestone should be a trustworthy experimental release, with a clear VM/widget support boundary and reproducible installation. A higher normalized CCK count alone would not change the release decision.
