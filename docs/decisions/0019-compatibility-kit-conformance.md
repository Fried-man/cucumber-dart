# ADR-0019: Compatibility kit conformance strategy

- **Status:** Proposed
- **Date:** 2026-10-06
- **Design:** §10

## Context

CCK v31 has 49 samples. Each one has a feature file, an expected `.ndjson`, and reference step definitions in
TypeScript. The first-party harnesses differ in how strict they are:

| Harness | How it compares | Samples skipped |
|---|---|---|
| cucumber-js | Deep-compares after removing ignored keys | 5 |
| cucumber-jvm | Compares leaf by leaf, per message type, in relative order | About 10 |
| cucumber-ruby | Compares only key sets | — |

The upstream Dart package is available on `feature/add_dart`.

## Decision (proposed)

- **Samples.**
  - Both hosts pin the same Git revision of `cucumber_compatibility_kit` as a dev dependency.
  - The upstream Dart loader reads `devkit/samples` from that checkout. The harness normalises feature
    file line endings to LF for Git checkouts on Windows.
- **Harness.**
  - Each sample has Dart glue equivalent to its reference `.ts` file.
  - It runs through the core `SerialHost` with incrementing IDs.
  - A subset also runs through the `dart test` host.
- **Normalisation:**
  - IDs are remapped to canonical IDs in order of first appearance, then compared exactly. This also checks that
    references point at the right messages.
  - Timestamps and durations are ignored.
  - For `meta`, only `protocolVersion` is checked.
  - The URI and line of code source references are ignored.
  - Error messages and stack traces are ignored.
  - Snippets are checked separately against Dart golden files.
  - Everything else is compared, including `stepMatchArguments` group offsets.
- **Order.** Message sequences are compared per type, plus partial-order assertions.
- **Extra fields** are tolerated.
- **Initial skips:**
  - `markdown`: no Gherkin-in-Markdown support in `cucumber_gherkin`;
  - `test-run-exception`: depends on fake-cucumber's `--error` switch.

## Consequences

- A stricter check than any first-party harness, with a published target of 47 out of 49 samples.
- Updating the Git pin updates the Dart loader and the reference samples together.
