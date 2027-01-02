# cucumber-dart

Cucumber for Dart: run Gherkin `.feature` files as `dart test` tests or Flutter widget tests, with Cucumber
Expressions, hooks, typed data tables and doc strings, and [Cucumber Messages](https://github.com/cucumber/messages)
reports (NDJSON, HTML and a console summary). 47 of the 49
[Cucumber Compatibility Kit](https://github.com/cucumber/compatibility-kit) samples pass
([compatibility report](docs/compatibility.md)).

**Start with the [guide](docs/guide/README.md)**: [getting started](docs/guide/getting-started.md),
[writing glue](docs/guide/writing-glue.md), [configuration](docs/guide/configuration.md),
[reports](docs/guide/reports.md), [running with `dart test`](docs/guide/package-test.md) and
[widget tests with Flutter](docs/guide/flutter.md).

## Packages

| Package | What it is |
|---|---|
| [`cucumber`](packages/cucumber/) | What test suites depend on: the `dart test` host, configuration, reports and the merge CLI |
| [`cucumber_flutter`](packages/cucumber_flutter/) | What Flutter widget-test suites depend on: features as `testWidgets` tests, with the `WidgetTester` in the World |
| [`cucumber_core`](packages/cucumber_core/) | The runner-agnostic engine and glue API, for building other hosts |

The packages are not on pub.dev yet ([design §14.1](docs/design.md#141-publishing)).
[`packages/cucumber/README.md`](packages/cucumber/README.md#install) shows how to depend on them from Git.

## Running the checks

From the repository root, run `dart pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed .`
and `dart analyze --fatal-infos`. CI uses Dart 3.14.0 for formatting. When updating dependencies, resolve the
root `pubspec.lock` with Dart 3.9.0 so the minimum SDK can use it too.
The engine alone supports Dart 3.8.0. CI runs its public example in a standalone consumer on that SDK,
separate from workspace dependency resolution. Widget tests run on Flutter 3.44.0 and stable.

Run the coverage checks from the respective package directories:

| Directory | Command |
|---|---|
| `packages/cucumber_core` | `dart ../../tool/coverage.dart` |
| `packages/cucumber` | `dart ../../tool/coverage.dart --matrix` (omit `--matrix` for a strict single-platform check) |
| `packages/cucumber_flutter` | `flutter pub get` then `dart ../../tool/coverage.dart` |

`packages/cucumber_flutter` has its own workspace. Run `dart analyze --fatal-infos` there too.

After resolving both workspaces, run `dart run tool/public_api.dart` and
`dart test tool/public_api_test.dart` at the root to check all five libraries
against the [public API baseline](docs/public-api.md#checking-api-changes).

The checks run randomized tests and enforce line and branch-line coverage in `lib/`
and `bin/`. See the [measurement limits and audited gaps](docs/coverage.md).
Inspect `coverage/lcov.info` for the Dart results. The Dart host combines raw
VM coverage from the suite, fixture processes and `bin/merge.dart --help`. Flutter emits separate
LCOV files (`lcov`, `timer`, `reset` and `outcomes`) in `coverage/`; the check resolves each against its
project and combines the lines and branch locations. To replay a seed, run `dart test --test-randomize-ordering-seed=SEED`
or `flutter test --test-randomize-ordering-seed=SEED`.

Windows alone retries manifest replacement on sharing violations. For `cucumber` on Linux or macOS,
use `dart ../../tool/coverage.dart --matrix` to validate the inputs and list local gaps. CI downloads
all four Dart matrix artifacts into `packages/cucumber/coverage/<os>-<sdk>/` and runs
`dart ../../tool/coverage.dart --combined` there to require full combined line coverage.
Branch lines are checked separately in each environment.

From the root, run `dart test tool/coverage_test.dart` to test the checker and
`python3 tool/mutate.py cucumber_core` to run the [targeted mutation checks](docs/coverage.md#mutation-checks).
Substitute `cucumber` or `cucumber_flutter` for the other packages.

## More

- [Design](docs/design.md) and [decision log](docs/decisions/README.md)
- [Performance](docs/performance.md): timings on a large suite, and how to measure them
