# Coverage review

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
- **Branch diagnostics:** remaining misses include alternate converter and
  glue layouts, native versus rewritten capture disagreements, duplicate
  cancellation, optional diagnostic fields, and filesystem error paths.
  Inspect `BRDA` records in the reports for the current source locations.
  CI requires full line coverage; branch counts vary with the VM.
