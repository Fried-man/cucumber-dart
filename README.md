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

Run the coverage checks from the respective package directories:

| Directory | Command |
|---|---|
| `packages/cucumber_core` | `dart run coverage:test_with_coverage --fail-under 89 -- --test-randomize-ordering-seed=random` |
| `packages/cucumber` | `dart run coverage:test_with_coverage --fail-under 94 -- --test-randomize-ordering-seed=random` |

`packages/cucumber_flutter` has its own workspace. Run `flutter pub get`, `dart analyze --fatal-infos` and
`flutter test` there.

## More

- [Design](docs/design.md) and [decision log](docs/decisions/README.md)
- [Performance](docs/performance.md): timings on a large suite, and how to measure them
