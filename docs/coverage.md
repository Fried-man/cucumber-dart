# Coverage review

## Branch-line audit

Windows, Dart 3.14.0 and Flutter 3.50.0. The starting point below was
reproduced with the original checker before editing. Each file's starting
counts are the **after** columns in the [previous review](#previous-review).
All files retained those line counts except `expressions/tree_regexp.dart`
(321/321 → 327/327). Files absent from the change tables retained both counts.

| Package | Lines before → after | Branch lines before → after |
|---|---:|---:|
| cucumber_core | 2396/2396 → 2402/2402 | 1124/1159 → 1159/1162 |
| cucumber | 1424/1424 → 1424/1424 | 624/653 → 653/653 |
| cucumber_flutter | 59/59 → 59/59 | 30/30 → 30/30 |

Each row below lists **all** originally missed branch lines, relative to
`lib/src/`. Bold locations still miss. Unless marked internal, these were
portable gaps in public behaviour. A location identifies a VM counter;
the description identifies the behaviour tested there.

| Core file | Before → after | Location and significance |
|---|---:|---|
| data/data_table.dart | 40/43 → 43/43 | 98 empty headerless maps; 162 unequal widths; 164 different cells of equal-sized tables |
| data/table_converter.dart | 107/117 → 117/117 | 65 preserve nested conversion error identity; 100 empty entry conversion; 221/222 nullable/required matrix cells; 229/230 nullable/required map values; 232 typed list of maps; 329 String-compatible `Pattern`; 415 raw doc string metadata; 447 fallback when a specific media type misses |
| data/table_diff.dart | 23/24 → 24/24 | 42 report a removed column even with equal row counts |
| expressions/parameter_types.dart | 39/41 → 40/41 | **121** upstream built-in fallback; 138 preferred transformer registered before or after a competitor |
| expressions/tree_regexp.dart | 129/133 → 135/136 | **195** native group-count disagreement; 197 same span but different captures from a legacy numeric escape; 478 unterminated name at registration; 516 literal braces after a group. Now 196/198/492/534. Internal matcher tests. |
| gherkin/gherkin_index.dart | 25/26 → 26/26 | 44 featureless document has no scenario for an unrelated pickle |
| glue/glue.dart | 53/56 → 56/56 | 173/174 label After and BeforeStep errors; 456 label duplicate entry converters |
| glue/support_code_library.dart | 90/92 → 91/92 | **490** exhaustive hook-kind switch; 520 defer concrete hook parameter when World is unknown (internal loader) |
| plan/plan_nodes.dart | 48/49 → 49/49 | 226 detached pickle remains at root (internal tree builder) |
| runtime/message_bus.dart | 33/35 → 35/35 | 58/77 repeated start and close must not replay or close twice (internal bus) |
| runtime/snippets.dart | 20/21 → 21/21 | 95 order combined multiline arguments by index (internal Messages fixture) |
| runtime/test_case_runner.dart | 127/130 → 130/130 | 545 asynchronous conversion after interruption; 794 simultaneous host abort preserves the first timeout; 825 a late error fails the run without attaching to a finished case |
| source_reference.dart | 19/21 → 21/21 | 25 best-effort caller capture when the working directory disappears (VM I/O override); 35 ignore a native frame lacking a line (internal trace parser) |

| Host file | Before → after | Location and significance |
|---|---:|---|
| buffered_sink.dart | 12/14 → 14/14 | 38/44 exact flush boundary for writeAll/writeCharCode (internal chunk observer) |
| configuration.dart | 84/86 → 86/86 | 223 environment false overrides YAML true; 432 explicit timeout `none` (resolver) |
| merge_command.dart | 105/109 → 109/109 | 187 invalid or nonpositive part count; 310 filesystem denial during globbing; 374 malformed sidecar falls back to file name; 556 directory glob finds no messages |
| options.dart | 14/25 → 25/25 | 144 glue count, 145 World factory type, 146 features, 148 names, 150 order, 151 dry run, 153 plugins, 154 suite, 155 profile, 156 map tags, 157 timeout in diagnostics; keep parameters redacted |
| report_merging.dart | 92/97 → 97/97 | 257 revision persisted; 293 absent directory; 317 malformed JSON; 319 removal between listing and reading; 392 failure opening the pruning directory (internal filesystem tests). Also exercise 388 concurrent removal because root can bypass Unix read-only permissions. |
| suite.dart | 9/11 → 11/11 | 163 host supplies retry guard before glue; 192 no enclosing pubspec (internal discovery helper) |
| summary.dart | 75/78 → 78/78 | 282 infer scenario hook position; 318 generic run hook; 423 suppress missing source location when hook definitions are absent |

### Remaining core locations

All three count as uncovered. The checker fails on any other missed location.
Revisit these on SDK or dependency updates; remove a baseline entry once its
path is reliably exercised. Moving a line requires reviewing its new location.

- `expressions/parameter_types.dart:121`: the dependency registers only
  built-ins covered by the preceding typed arms. Custom glue goes through
  `define`, never this adapter. Retain the unknown-type witness for future
  upstream registrations; test it when a release adds another built-in.
- `expressions/tree_regexp.dart:196`: the rewritten index list has one
  entry per parsed capture. Count disagreement requires a shape parser/VM
  discrepancy. Retain the defensive comparison. A valid legacy `\k<(a)>`
  previously lost the native capture: the new failing regression led to
  parsing the opening parenthesis separately. `(a\k<)(b>)` also lost its
  second capture. The parser now respects adjacent groups within a parameter
  while preserving the arity error for incomplete escapes spanning two
  Cucumber Expression parameters. Equal-count disagreement is
  independently exercised by `(a)\2|aa`. Add any further real VM disagreement
  as a differential regression before changing the parser.
- `glue/support_code_library.dart:490`: the record assignment from an
  exhaustive enum switch retains a zero branch counter despite exercising
  all six hook kinds and all three context types. No seventh kind or invalid
  record shape can be provided through typed glue. Treat as an instrumentation
  limitation unless a VM source report identifies another reachable path.

The late-error handler previously tested `active` twice without an async
boundary. The attempt now owns that decision; the caller still checks the
bus before dispatch. The tests distinguish an active step, a finished case
and a finished run. Filtered widget tests count native setups independently
of World creation, so teardown verifies only selected scenarios. A separate
probe checks that failed reset skips setup but allows cleanup.

### Validation

Randomized Windows runs went from 230 to 247 passing core tests, 381 to 396
host tests and 22 to 23 widget tests (final seeds 1979198209, 2361037864
and 1620460329). The two core and three host skips were unchanged. That
adds 33 package cases, counting parameterized cases individually, plus 20
checker tests. Strengthened 11 existing core tests (three data, one glue,
one plan, two foundations and four runner), two host tests (hosting and
options) and three widget suite teardowns. Two teardown implementations
now share one hook checker. No tests removed or merged.

Ubuntu 24.04 under WSL reproduced the core branch counts on both Dart SDKs.
3.14.0 measured 2402/2402 core and 1419/1424 host lines, 653/653 host
branch lines. 3.9.0 measured 2403/2403 and 1420/1425, 652/652 host branch
lines. Only 3.9.0 attributed lines to `glue/glue.dart:460`,
`merge_command.dart:113` and `summary.dart:248`; only 3.14.0 reported
`merge_command.dart:88` and branch `merge.dart:256`. The five Unix line
gaps are listed in the previous review. The three source-matched local
host reports covered 1426/1426 distinct lines together. macOS and the
four-artifact Actions check still require hosted verification.

One Linux 3.14.0 concurrent run timed out in the existing isolate lock
test (seed 2865373048). The same seed passed in isolation, as did a second
seed and two full reruns. The cause remains unconfirmed. Linux Flutter
3.44.0, 3.44.1 and 3.50.4 each covered 59/59 lines and 30/30 branch lines.

### Measurement and reproduction

Use the [root commands](../README.md#running-the-checks). `dart test
tool/coverage_test.dart` exercises parser, aggregation and failure paths.
To replay a CI failure, use the job's OS, SDK, checkout and printed seed.
Run the following from the affected package (replace the example seed):

```sh
dart test --test-randomize-ordering-seed=1979198209 -r expanded
```

For Flutter, use `flutter pub get` followed by `flutter test --no-pub
--test-randomize-ordering-seed=1620460329`. For a single widget scenario:

```sh
flutter test --no-pub test/cucumber_widgets_test.dart --plain-name 'with a FlutterWorld Widgets tapping a button'
```

These commands isolate test failures. For collection failures, also run
the full package checker, which sets `COLLECT_COVERAGE=1` for child tests.

The pinned `coverage` 1.16.2 collector (`lib/src/collect.dart`) increments
`branchHits[line]` for a hit and uses `putIfAbsent(line, 0)` for misses.
`formatter.dart` always writes `BRDA:line,0,0,count`. Outcomes on a line can
collapse, including different VM token positions. A positive count cannot
establish condition coverage. On Linux, for example, `report_merging.dart`
481 and 488 had branch hits despite zero DA hits on those Windows retry
lines. SDK 3.9.0 also emitted 652 host branch lines versus 653 on 3.14.0.

Run each checker from its package. It deletes prior producer output, checks
exit codes, and compares the Dart raw union (including zero-only locations)
with formatted LCOV. The host consumer-only suite imports core, so its raw
report must contain core records. Only the host `lib/` and `bin/` feed its
score. Flutter has no raw JSON here; its four LCOV files must agree on
locations before merging hits. The CLI runs paused on exit for collection.
Export libraries, the constants file and abstract interfaces listed below
are fingerprinted after LF normalization. If absent and changed, inspect the
source for executable code before updating a fingerprint in `tool/lcov.dart`.
Any emitted records still count. No validator can recover a location omitted
consistently by the VM itself.

For the host, run `dart ../../tool/coverage.dart --matrix` on each producer.
Copy `coverage/lcov.info` and `coverage/lcov.json` together to
`coverage/{linux-3.9.0,linux-3.14.0,macos-3.14.0,windows-3.14.0}/`
on the combining machine, one directory per origin. Run
`dart ../../tool/coverage.dart --combined`. Use the same checkout and CI
run/attempt environment throughout. SHA-256 binds the report and normalized
sources to the metadata; this checks accidental staleness within trusted
jobs. Branches are enforced separately. Only line locations are unioned,
with `--matrix` allowing just the five Windows-specific lines on Unix.
The default command requires every line locally and will fail on Unix.
Re-run the entire matrix for a new workflow attempt.

The upstream Dart [Messages](https://github.com/cucumber/messages/tree/main/dart)
and [Expressions](https://github.com/cucumber/cucumber-expressions/tree/main/dart)
workflows use `coverage:test_with_coverage --fail-under 100`, public API
tests and acceptance/conformance fixtures. Expressions also tests Chrome.
[Gherkin](https://github.com/cucumber/gherkin/tree/main/dart) combines raw
unit and CLI acceptance coverage before formatting. These are useful line
coverage precedents; none establishes portable branch identifiers.

## Mutation checks

Windows control and mutation runs, seed 731. Counts are distinct final
edits; repeat executions during investigation count once.

| Package | Generated | Executed | Assertion kills | Survived | Equivalent | Invalid | Timeout | Unclassified | Sample detection |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| cucumber_core | 18 | 18 | 18 | 0 | 0 | 0 | 0 | 0 | 18/18 |
| cucumber | 21 | 21 | 21 | 0 | 0 | 0 | 0 | 0 | 21/21 |
| cucumber_flutter | 5 | 5 | 5 | 0 | 0 | 0 | 0 | 0 | 5/5 |

Sample detection = assertion kills / (executed − proven equivalent −
invalid). Timeouts and unclassified runs receive no credit. This is a
targeted regression suite; a project-wide mutation score is unknown.
The 12 direct option reversals are generated from `merge`. Other edits
target chosen contracts: status and retry boundaries, hook and plugin
ordering, conversions, capture offsets, World copies, message references,
suggestions, late errors, validation, CLI exits, locks and widget lifecycle.
Text edits require manual review when production syntax changes and cannot
establish equivalence. The runner checks for a failing assertion in a
completed run; the logs establish which assertion caught the change.

Removing the failed-status retry guard originally survived. Tests now
check passed, skipped and undefined attempts with a retry budget. Seven
reversed overrides survived when only one side was set: glue, World, names,
order, suite name, profile and scenario timeout. The new test sets both
sides, including explicit empty lists. Dropping suggestions previously
caused a lookup error; the test now asserts cardinality and pickle step ID.
Dropping late errors triggered a timeout while awaiting the missing error.
After draining microtasks the test now checks the exact error once, so
loss fails immediately. All were rerun. No equivalent or unreachable
mutations were set aside.

Run from the root with Python 3.9+, Git and the relevant SDKs on PATH:

```sh
python3 tool/mutate.py cucumber_core
python3 tool/mutate.py cucumber
python3 tool/mutate.py cucumber_flutter
```

The weekly/manual workflow runs all three. The driver copies tracked and
non-ignored working files to a temporary workspace, resolves dependencies,
runs a clean control, then makes one unique replacement per focused run.
Each source is restored and compared byte-for-byte in `finally`. A forced
kill can leave a disposable copy; the checkout never receives a mutation.
The normal test runners compile actual Dart (including async code, records,
patterns and switches). A fixed seed and targeted files bound cost. The
lock mutations use only acquisition and release tests because a deliberately
leaked guard could deadlock later acquisitions.

Inspect `coverage/mutation/<package>/results.json` and `<number>.log`.
Check the assertion and the changed contract. For a survivor, replay the
focused suite with seed 731, then try the wider suite in a disposable copy.
Add a public regression for an observable difference. Record equivalent or
unreachable cases with evidence. A timeout, load failure, missing reporter
completion or unclassified exception requires investigation. The job fails
on inconclusive results or survivors. It uses no repository-wide score gate.

Tool review: [dart_mutant 0.2.2](https://pub.dev/packages/dart_mutant/versions/0.2.2)
(MIT, Dart ≥3.11) offers resolved AST mutations, compiler checks and batched
Flutter tests. [butcher 0.3.0](https://pub.dev/packages/butcher/versions/0.3.0)
(MIT, Dart ≥3.12) supports workspace sandboxes and separate timeout reporting.
Both are recent releases with analyzer 14 dependencies and require a newer
tool SDK than our Dart minimum. [mutation_test 1.8.1](https://pub.dev/packages/mutation_test/versions/1.8.1)
(BSD-style, Dart ≥3) configures literal/regex edits and separate compile/test
commands. None of these documented operators establishes our message,
widget or lock contracts automatically. This was a documentation and package
metadata comparison, not a benchmark of syntax coverage or reliability.
The [Cucumber-JS discussion](https://github.com/cucumber/cucumber-js/issues/1710)
illustrates the cost of repeated launches with Stryker. Runner integrations
alone do not establish an official Cucumber mutation threshold.

## Previous review

Snapshot of the change from `de944df`, measured on Windows with Dart 3.14.0
and Flutter 3.50.0. See the [local checks](../README.md#running-the-checks)
for current results. Counts are covered/observed, including generated function
checks. Paths are relative to `lib/src/` unless marked `bin/`.

The baseline uses `dart test --branch-coverage --coverage-path=coverage/base.info`
and the equivalent Flutter command. The first randomized Flutter run (seed
731) exposed an order dependency. The original suite also ran in declaration
order to confirm its baseline. The new checks include fixture VMs and the CLI,
so the change includes both new tests and more complete measurement.

| Package | Lines before | Lines after | Branches before | Branches after |
|---|---:|---:|---:|---:|
| cucumber_core | 2140/2391 | 2396/2396 | 953/1161 | 1124/1159 |
| cucumber | 1342/1418 | 1424/1424 | 574/652 | 624/653 |
| cucumber_flutter | 37/59 | 59/59 | 20/30 | 30/30 |

The Linux run (Ubuntu 24.04, Dart 3.14.0) covered 2396/2396 core lines
and 1419/1424 host lines. The five host gaps all ran on Windows:
`merge_command.dart:301` normalizes Windows glob separators and
`report_merging.dart:481,487,488,491` implements the Windows retry loop,
limit, error-code check and backoff. The matrix check requires every
platform report before applying the line threshold. SDK versions can
attribute different lines to the same code: Dart 3.9.0 on Windows reported
2397/2397 and 1425/1425 respectively.

## cucumber_core

| File | Lines before | Lines after | Branches before | Branches after |
|---|---:|---:|---:|---:|
| data/data_table.dart | 70/76 | 76/76 | 36/43 | 40/43 |
| data/doc_string.dart | 7/11 | 11/11 | 4/6 | 6/6 |
| data/table_converter.dart | 183/198 | 198/198 | 98/117 | 107/117 |
| data/table_diff.dart | 48/50 | 50/50 | 22/24 | 23/24 |
| exceptions.dart | 11/20 | 20/20 | 8/11 | 11/11 |
| expressions/parameter_types.dart | 80/86 | 86/86 | 35/41 | 39/41 |
| expressions/step_expression.dart | 14/14 | 14/14 | 7/7 | 7/7 |
| expressions/tree_regexp.dart | 303/317 | 321/321 | 119/132 | 129/133 |
| filter/pickle_filter.dart | 30/30 | 30/30 | 18/18 | 18/18 |
| filter/pickle_order.dart | 19/23 | 23/23 | 13/16 | 16/16 |
| gherkin/gherkin_index.dart | 35/36 | 36/36 | 24/26 | 25/26 |
| gherkin/source_loader.dart | 23/23 | 23/23 | 10/10 | 10/10 |
| glue/definitions.dart | 35/35 | 35/35 | 20/20 | 20/20 |
| glue/function_shapes.g.dart | 45/129 | 129/129 | 25/94 | 94/94 |
| glue/glue.dart | 85/92 | 92/92 | 46/56 | 53/56 |
| glue/support_code_library.dart | 214/224 | 224/224 | 82/92 | 90/92 |
| plan/plan_nodes.dart | 72/86 | 86/86 | 41/49 | 48/49 |
| plan/suite_plan.dart | 143/163 | 163/163 | 47/59 | 59/59 |
| runtime/errors.dart | 18/19 | 19/19 | 8/9 | 9/9 |
| runtime/ids.dart | 34/36 | 36/36 | 15/16 | 16/16 |
| runtime/message_bus.dart | 48/53 | 53/53 | 29/35 | 33/35 |
| runtime/platform.dart | 12/13 | 13/13 | 8/9 | 9/9 |
| runtime/plugin.dart | 11/11 | 11/11 | 7/7 | 7/7 |
| runtime/results.dart | 10/13 | 13/13 | 10/12 | 12/12 |
| runtime/snippets.dart | 43/45 | 45/45 | 19/21 | 20/21 |
| runtime/test_case_assembler.dart | 38/38 | 38/38 | 15/15 | 15/15 |
| runtime/test_case_runner.dart | 380/406 | 406/406 | 112/130 | 127/130 |
| runtime/user_code_runner.dart | 22/23 | 22/22 | 11/12 | 11/11 |
| source_reference.dart | 24/35 | 37/37 | 15/23 | 19/21 |
| status.dart | 23/23 | 23/23 | 19/19 | 19/19 |
| world/context.dart | 20/20 | 20/20 | 11/11 | 11/11 |
| world/parameters.dart | 20/23 | 23/23 | 8/10 | 10/10 |
| world/world.dart | 20/20 | 20/20 | 11/11 | 11/11 |

## cucumber

| File | Lines before | Lines after | Branches before | Branches after |
|---|---:|---:|---:|---:|
| bin/merge.dart | absent | 2/2 | absent | 1/1 |
| attachments.dart | 7/7 | 7/7 | 2/2 | 2/2 |
| buffered_sink.dart | 27/27 | 27/27 | 12/14 | 12/14 |
| configuration.dart | 173/178 | 178/178 | 80/86 | 84/86 |
| discovery.dart | 78/82 | 86/86 | 34/35 | 35/35 |
| host.dart | 123/138 | 138/138 | 47/57 | 57/57 |
| merge.dart | 149/152 | 152/152 | 77/79 | 79/79 |
| merge_command.dart | 213/238 | 238/238 | 88/109 | 105/109 |
| merge_lock.dart | 27/31 | 31/31 | 18/22 | 22/22 |
| options.dart | 53/53 | 53/53 | 14/25 | 14/25 |
| platform.dart | 23/23 | 23/23 | 9/9 | 9/9 |
| plugins.dart | 63/63 | 63/63 | 28/28 | 28/28 |
| report_merging.dart | 179/189 | 189/189 | 86/97 | 92/97 |
| suite.dart | 33/43 | 43/43 | 4/11 | 9/11 |
| summary.dart | 194/194 | 194/194 | 75/78 | 75/78 |

## cucumber_flutter

| File | Lines before | Lines after | Branches before | Branches after |
|---|---:|---:|---:|---:|
| flutter_world.dart | 15/21 | 21/21 | 9/13 | 13/13 |
| widget_suite.dart | 22/38 | 38/38 | 11/17 | 17/17 |

## Findings

- **Missing behaviour and boundaries:** typed table and doc string conversion,
  pattern arity and optional captures, source locations, plan metadata,
  JSON parameter trees, and the plugin backlog boundary. The generated
  signature checks account for 84 of the original core misses.
- **Errors and lifecycle:** failed World construction, interrupted startup,
  repeated and concurrent execution, failed hooks and observers, late
  attachments, malformed event sequences, unreadable files and lock cleanup.
  Flutter checks now run in the owning suite's teardown, independent of
  scenario order. The child processes verify both native failures and reports.
- **Platform behaviour:** absolute Windows globs needed the fixed directory
  prefix separated from the pattern. Windows also exercises manifest
  replacement retries. VM capture limits and support for scoped regexp flags
  vary by SDK. The tests exercise both VM limits and the unsupported syntax
  diagnostic on older Dart.
- **Defensive paths and testability:** the native regexp constructor rejects
  malformed input before the shape parser can explain it. Registration now
  counts groups directly from the pattern and still validates native syntax.
  The parser no longer builds an instrumented matcher just to count arguments.
  Source parsing and entropy selection are separate from stack capture and
  UUID formatting. The unused internal `UserCodeResult.succeeded` getter had
  no callers or exports; results already derive status from the error.
- **Scope:** no coverage-ignore directives. The VM emits no executable lines
  for the export libraries `cucumber_core.dart`, `engine.dart`, `cucumber.dart`,
  `hosting.dart`, `cucumber_flutter.dart`, the constants in `src/version.dart`
  or the interfaces in `src/world/scenario.dart`. The checker inventories
  these files and counts any records they emit.
- **Branch diagnostics at that revision:** misses included alternate converter and
  glue layouts, native versus rewritten capture disagreements, duplicate
  cancellation, optional diagnostic fields, and filesystem error paths.
  See the [current audit](#branch-line-audit) for the updated gates.
