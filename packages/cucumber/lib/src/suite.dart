import 'dart:async';
import 'dart:io';

import 'package:cucumber_core/engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' show Timeout;

import 'configuration.dart';
import 'discovery.dart';
import 'host.dart';
import 'options.dart';
import 'platform.dart';
import 'plugins.dart';
import 'report_merging.dart';

/// Declares a Cucumber suite as `package:test` tests (design §4.8).
///
/// ```dart
/// // test/cucumber_test.dart  →  dart test
/// import 'package:cucumber/cucumber.dart';
///
/// void main() => cucumber(
///   features: ['features/'],
///   world: BellyWorld.new,
///   glue: bellyGlue,
/// );
/// ```
///
/// This is shorthand for `CucumberSuite<W>(CucumberOptions(...)).declare()`;
/// see [CucumberOptions] for the options and [CucumberSuite.declare] for what
/// is declared. Settings from `cucumber.yaml` and `CUCUMBER_*` environment
/// variables take precedence over the arguments (design §4.9).
void cucumber<W extends Object>({
  required List<Glue> glue,
  W Function()? world,
  List<String>? features,
  String? tags,
  List<String>? names,
  int? retry,
  String? order,
  bool? dryRun,
  bool? failOnEmpty,
  Map<String, Object?>? worldParameters,
  List<String>? plugins,
  List<Plugin>? observers,
  String? suiteName,
  String? profile,
  bool? mapTags,
  Timeout? scenarioTimeout,
}) => CucumberSuite<W>(
  CucumberOptions(
    glue: glue,
    world: world,
    features: features,
    tags: tags,
    names: names,
    retry: retry,
    order: order,
    dryRun: dryRun,
    failOnEmpty: failOnEmpty,
    worldParameters: worldParameters,
    plugins: plugins,
    observers: observers,
    suiteName: suiteName,
    profile: profile,
    mapTags: mapTags,
    scenarioTimeout: scenarioTimeout,
  ),
).declare();

/// A Cucumber suite whose World type is [W] (ADR-0012).
///
/// [W] is the type created by [CucumberOptions.world]; step and hook bodies
/// that take a World are checked against it. Dart infers it from the options:
///
/// ```dart
/// void main() => CucumberSuite(sharedOptions).declare();
/// ```
final class CucumberSuite<W extends Object> {
  /// Creates a suite with [options].
  CucumberSuite(this.options);

  /// The options given in code.
  final CucumberOptions<W> options;

  /// Declares the suite in the current `package:test` scope. This is fully
  /// synchronous, so call it directly from `main()` (or a [group] body):
  ///
  /// 1. resolves the configuration from [options], `cucumber.yaml` and the
  ///    environment;
  /// 2. finds and reads the feature files;
  /// 3. parses them, loads the glue, and filters and orders the scenarios;
  /// 4. declares a group per feature, rule, scenario outline and examples, a
  ///    test per scenario or example row, and lifecycle hooks that start
  ///    the run only if a Cucumber test is selected. When the enclosing
  ///    scope runs, its teardown closes plugins even for an empty selection.
  ///    Allocate resources on the first message: a completely filtered
  ///    native scope has no teardown.
  ///
  /// The `message:` and `html:` outputs are merged reports (design §8.4):
  /// the suite writes its messages to a report part in
  /// `build/.cucumber/parts/<runId>/`, and `tearDownAll` rewrites each output
  /// from the parts of every suite of the run that configures it, so one
  /// `dart test` run of several entry files leaves one report.
  ///
  /// Invalid glue throws a `GlueException`, and an invalid configuration
  /// throws a [CucumberConfigurationException], so `dart test` reports a
  /// load failure for the test file.
  void declare() => declareCucumberSuite<W>(options);
}

/// Declares a suite with [options] like [CucumberSuite.declare], for hosts
/// built on the `dart test` host (such as `cucumber_flutter`):
///
/// - [defaultWorld] creates the World when [options] has no `world`
///   (default: a `DefaultWorld`);
/// - [declareScenario] declares the test of each scenario (default:
///   `package:test`'s `test`);
/// - [retryGuard] creates a `Before` hook once if the resolved retry count
///   is positive. The hook runs on every attempt subject to its tags and
///   order; inspect `Scenario.attempt` to skip the initial attempt.
/// - [registerHostFailures] installs error forwarding in each feature group.
///   Forward post-body errors before teardown; completed steps stay intact.
/// - [afterUserCode] is passed to `SuitePlan.create`: it runs after each
///   step and hook body, and an error it throws fails that step or hook.
///
/// Everything else (configuration, discovery, groups, `setUpAll` and
/// `tearDownAll`, outcomes and reports) is the same as for
/// [CucumberSuite.declare].
void declareCucumberSuite<W extends Object>(
  CucumberOptions<W> options, {
  W Function()? defaultWorld,
  ScenarioTestDeclarer declareScenario = declarePackageTest,
  Before Function()? retryGuard,
  void Function(void Function(Object, StackTrace) report)? registerHostFailures,
  FutureOr<void> Function()? afterUserCode,
}) {
  final glue = options.glue;
  if (glue == null) {
    throw CucumberConfigurationException(
      'No glue: pass the step definitions and hooks with CucumberOptions(glue: ...).',
    );
  }
  final world = options.world ?? defaultWorld;

  final packageRoot = findPackageRoot(Directory.current.path);
  final platform = IoCucumberPlatform();
  final config = resolveConfiguration(
    options,
    packageRoot: packageRoot,
    environment: platform.environment,
  );
  final features = discoverFeatures(config.features, packageRoot: packageRoot);
  final suiteName = config.suiteName?.trim() ?? '';
  final merging = ReportMerging(
    revision:
        platform.environment['GITHUB_SHA'] ??
        platform.environment['CI_COMMIT_SHA'],
    outputDirectory: p.join(packageRoot, outputDirectoryName),
    runId: resolveRunId(platform.environment),
    invocation: resolveRunId(
      {...platform.environment}..remove('CUCUMBER_RUN_ID'),
    ),
    suiteId: suiteName.isNotEmpty ? suiteName : testFileSuiteId(packageRoot),
  );
  final plan = SuitePlan.create<W>(
    features: features.sources,
    glue: [if (config.retry > 0 && retryGuard != null) retryGuard(), ...glue],
    world: world,
    options: config.toRunOptions(lines: features.lines),
    plugins: createPlugins(
      config.plugins,
      packageRoot: packageRoot,
      merging: merging,
    ),
    platform: platform,
    afterUserCode: afterUserCode,
  );
  if (plan.pickles.isEmpty && plan.parseErrors.isEmpty) {
    final noFiles = features.sources.isEmpty;
    if (config.failOnEmpty ?? noFiles) {
      throw CucumberConfigurationException(
        noFiles
            ? 'No feature files found for ${config.features}.'
            : 'No scenarios selected from ${config.features}. '
                  'Check the tag, name and line filters.',
      );
    }
  }
  PackageTestHost(
    packageRoot: packageRoot,
    mapTags: config.mapTags,
    scenarioTimeout: config.scenarioTimeout,
    declareScenario: declareScenario,
    registerHostFailures: registerHostFailures,
  ).declare(plan);
}

/// The package root for [directory]: the closest directory at or above it
/// that contains a `pubspec.yaml`, or [directory] itself if there is none.
///
/// `dart test` runs in the package root, so this is normally [directory].
String findPackageRoot(String directory) {
  var current = p.normalize(p.absolute(directory));
  while (true) {
    if (File(p.join(current, 'pubspec.yaml')).existsSync()) return current;
    final parent = p.dirname(current);
    if (parent == current) return p.normalize(p.absolute(directory));
    current = parent;
  }
}
