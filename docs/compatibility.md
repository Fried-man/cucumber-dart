# Compatibility kit conformance

This report lists every sample of the [Cucumber Compatibility Kit][cck] (CCK) and its result through each of
cucumber-dart's hosts, with the reason for each sample that is skipped.

- **Kit:** [`cucumber_compatibility_kit`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/dart) (49 samples), pinned to a commit from `feature/add_dart`.
- **Plan:** [design §10][design-10] and [ADR-0019](decisions/0019-compatibility-kit-conformance.md). The target of
  milestone M6, 47 of 49 samples ([design §14][design-14]), is met by both hosts.
- **Kept current by** [`packages/cucumber/test/compatibility_report_test.dart`][report-test], which fails when this
  report no longer lists the upstream samples or the skip lists that the conformance tests use. The conformance tests
  fail when a sample that is not skipped does not pass, so "passes" below means "passes in CI".

## How a sample is checked

Each sample has Dart glue equivalent to its reference TypeScript step definitions
([`samples.dart`](../packages/cucumber_core/test/compatibility/samples.dart)), and its `.arguments.txt` is translated
into options (`--retry 2` becomes `retry: 2`, `--order reverse` becomes `order: 'reverse'`). The messages the host
emits are compared with the sample's `.ndjson` ([design §10][design-10]):

- IDs are remapped to canonical IDs in order of first appearance and compared exactly, so every reference must point
  at the right message.
- Timestamps, durations, `meta` contents, the URI and line of code source references, error messages, exception
  details and snippet code are ignored. Extra fields are tolerated. The engine and host tests check the reported
  protocol version separately because the pinned samples may use an older version.
- Everything else is compared per message type, including Gherkin locations, statuses, step match argument offsets
  and attachment bodies.
- Partial-order assertions check that nothing is referenced before it is emitted, that everything started is
  finished, and that nesting is respected.

| Host | Test | How it runs the samples |
|---|---|---|
| `SerialHost` (`cucumber_core`) | [`test/compatibility/compatibility_test.dart`](../packages/cucumber_core/test/compatibility/compatibility_test.dart) | In process, one `SuitePlan` per sample, with incrementing IDs |
| `dart test` host (`cucumber`) | [`test/compatibility_host_test.dart`](../packages/cucumber/test/compatibility_host_test.dart) | One `dart test` run of the fixture project [`fixtures/cck`](../packages/cucumber/fixtures/cck/), which declares each sample with `cucumber()` and writes its messages with the `message:` plugin. The test also checks that `package:test` saw the outcome that the messages report for each scenario |

## Summary

| Host | Passing | Skipped | Samples |
|---|---|---|---|
| `SerialHost` | 47 | 2 | 49 |
| `dart test` host | 47 | 2 | 49 |

## Skip lists

### `SerialHost`

| Sample | Reason |
|---|---|
| `markdown` | The source is Gherkin in Markdown (`markdown.feature.md`, media type `text/x.cucumber.gherkin+markdown`). The Dart port of cucumber/gherkin, [`cucumber_gherkin`][gherkin-dart] 43.1.2, only has the classic token matcher, while the upstream JavaScript parser also has a Markdown one ([`GherkinInMarkdownTokenMatcher`][gherkin-markdown]). Directories and globs accordingly only select `*.feature` files ([design §5.10][design-5-10]). Markdown support in `cucumber_gherkin` is on the upstream wishlist ([design §11][design-11]). |
| `test-run-exception` | The sample's argument is `--error`, a switch of fake-cucumber, the reference implementation that generates the kit's messages (now in the kit's [devkit][devkit]). It makes fake-cucumber throw outside step and hook code right after `testRunStarted`, and the sample expects only `testRunFinished` with `success: false` and the `exception`. cucumber-dart has no such switch, and glue cannot cause an error outside user code, because an error in a step or hook only fails that step or hook ([design §5.3][design-5-3], [§5.4][design-5-4]). `SuitePlan` reports internal errors the way the sample expects ([design §5.9][design-5-9]), but this sample cannot exercise it. |

### `dart test` host

The `dart test` host runs the same engine, so it skips the samples above. It skips no others: every sample that
passes through the `SerialHost` also passes through `dart test`, including `empty`, whose scenario has no steps.

## Results

| Sample | Arguments | `SerialHost` | `dart test` host |
|---|---|---|---|
| [`all-statuses`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/all-statuses/) |  | passes | passes |
| [`ambiguous`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/ambiguous/) |  | passes | passes |
| [`attachments`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/attachments/) |  | passes | passes |
| [`backgrounds`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/backgrounds/) |  | passes | passes |
| [`cdata`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/cdata/) |  | passes | passes |
| [`data-tables`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/data-tables/) |  | passes | passes |
| [`data-tables-doc-strings`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/data-tables-doc-strings/) |  | passes | passes |
| [`data-tables-with-expression`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/data-tables-with-expression/) |  | passes | passes |
| [`doc-strings`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/doc-strings/) |  | passes | passes |
| [`doc-strings-with-expression`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/doc-strings-with-expression/) |  | passes | passes |
| [`empty`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/empty/) |  | passes | passes |
| [`examples-tables`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/examples-tables/) |  | passes | passes |
| [`examples-tables-attachment`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/examples-tables-attachment/) |  | passes | passes |
| [`examples-tables-undefined`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/examples-tables-undefined/) |  | passes | passes |
| [`examples-tables-undefined-multiple`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/examples-tables-undefined-multiple/) |  | passes | passes |
| [`failedish-combinations`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/failedish-combinations/) |  | passes | passes |
| [`global-hooks`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/global-hooks/) |  | passes | passes |
| [`global-hooks-afterall-error`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/global-hooks-afterall-error/) |  | passes | passes |
| [`global-hooks-attachments`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/global-hooks-attachments/) |  | passes | passes |
| [`global-hooks-beforeall-error`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/global-hooks-beforeall-error/) |  | passes | passes |
| [`hooks`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks/) |  | passes | passes |
| [`hooks-attachment`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks-attachment/) |  | passes | passes |
| [`hooks-conditional`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks-conditional/) |  | passes | passes |
| [`hooks-named`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks-named/) |  | passes | passes |
| [`hooks-skipped`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks-skipped/) |  | passes | passes |
| [`hooks-undefined`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/hooks-undefined/) |  | passes | passes |
| [`markdown`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/markdown/) |  | skipped | skipped |
| [`minimal`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/minimal/) |  | passes | passes |
| [`multiple-features`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/multiple-features/) |  | passes | passes |
| [`multiple-features-reversed`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/multiple-features-reversed/) | `--order reverse` | passes | passes |
| [`parameter-types`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/parameter-types/) |  | passes | passes |
| [`pending`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/pending/) |  | passes | passes |
| [`pending-exception`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/pending-exception/) |  | passes | passes |
| [`regular-expression`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/regular-expression/) |  | passes | passes |
| [`retry`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/retry/) | `--retry 2` | passes | passes |
| [`retry-ambiguous`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/retry-ambiguous/) | `--retry 2` | passes | passes |
| [`retry-pending`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/retry-pending/) | `--retry 2` | passes | passes |
| [`retry-undefined`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/retry-undefined/) | `--retry 2` | passes | passes |
| [`rules`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/rules/) |  | passes | passes |
| [`rules-backgrounds`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/rules-backgrounds/) |  | passes | passes |
| [`skipped`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/skipped/) |  | passes | passes |
| [`skipped-exception`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/skipped-exception/) |  | passes | passes |
| [`skipped-failing-hook`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/skipped-failing-hook/) |  | passes | passes |
| [`stack-traces`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/stack-traces/) |  | passes | passes |
| [`test-run-exception`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/test-run-exception/) | `--error` | skipped | skipped |
| [`undefined`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/undefined/) |  | passes | passes |
| [`undefined-multiple`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/undefined-multiple/) |  | passes | passes |
| [`unknown-parameter-type`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/unknown-parameter-type/) |  | passes | passes |
| [`unused-steps`](https://github.com/cucumber/compatibility-kit/tree/d1e6ab01075b55b7cd236ec5568953c133e733e9/devkit/samples/unused-steps/) |  | passes | passes |

[cck]: https://github.com/cucumber/compatibility-kit
[devkit]: https://github.com/cucumber/compatibility-kit/tree/main/devkit
[gherkin-dart]: https://pub.dev/packages/cucumber_gherkin
[gherkin-markdown]: https://github.com/cucumber/gherkin/blob/main/javascript/src/GherkinInMarkdownTokenMatcher.ts
[report-test]: ../packages/cucumber/test/compatibility_report_test.dart
[design-5-3]: design.md#53-step-execution-rules
[design-5-4]: design.md#54-hook-semantics
[design-5-9]: design.md#59-errors-outside-steps
[design-5-10]: design.md#510-discovery-filtering-and-ordering
[design-10]: design.md#10-compatibility-kit-plan-adr-0019-proposed
[design-11]: design.md#11-gaps-in-the-hosted-cucumber_expressions-adr-0020
[design-14]: design.md#14-milestones
