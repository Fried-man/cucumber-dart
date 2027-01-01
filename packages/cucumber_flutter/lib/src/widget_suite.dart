import 'package:cucumber/cucumber.dart';
import 'package:cucumber/hosting.dart';
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';

import 'flutter_world.dart';

/// Declares a Cucumber suite as Flutter widget tests (design §12).
///
/// ```dart
/// // test/cucumber_test.dart  →  flutter test
/// import 'package:cucumber_flutter/cucumber_flutter.dart';
///
/// void main() => cucumberWidgets(
///   features: ['features/'],
///   world: CounterWorld.new,
///   glue: counterGlue,
/// );
/// ```
///
/// This is shorthand for
/// `CucumberWidgetSuite<W>(CucumberOptions(...)).declare()`; the options are
/// those of `cucumber()` in `package:cucumber` (see [CucumberOptions]), and
/// `cucumber.yaml` and `CUCUMBER_*` environment variables take precedence
/// over them in the same way.
void cucumberWidgets<W extends Object>({
  required List<Glue> glue,
  W Function()? world,
  List<String>? features,
  String? tags,
  List<String>? names,
  int? retry,
  Future<void> Function(WidgetTester)? resetForRetry,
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
}) => CucumberWidgetSuite<W>(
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
  resetForRetry: resetForRetry,
).declare();

/// A Cucumber suite of widget tests whose World type is [W].
///
/// [W] is the type created by [CucumberOptions.world]; [cucumberWidgets]
/// infers it from its `world` argument. Without a `world`, each scenario
/// attempt gets a [DefaultFlutterWorld], and steps and hooks can take a
/// [FlutterWorld].
final class CucumberWidgetSuite<W extends Object> {
  /// Creates a suite with [options].
  CucumberWidgetSuite(this.options, {this.resetForRetry});

  /// Required for retries, including retries enabled by a shared profile.
  /// Runs after the old widget tree is unmounted, before application hooks.
  final Future<void> Function(WidgetTester)? resetForRetry;

  /// The options given in code.
  final CucumberOptions<W> options;

  /// Declares the suite in the current test scope, synchronously, so call it
  /// directly from `main()` (or a `group` body).
  ///
  /// It declares the same groups, `setUpAll` and `tearDownAll` as the
  /// `dart test` host of `package:cucumber`, and writes the same reports,
  /// but declares each scenario (or example row) with [testWidgets]:
  ///
  /// - steps and hooks run inside the widget test, so [FlutterWorld.tester]
  ///   gives them its [WidgetTester];
  /// - an exception that Flutter reports during a step or hook (for example,
  ///   while building a widget) fails that step or hook;
  /// - the test reports the scenario's final attempt, as under `dart test`.
  ///
  /// `testWidgets` does not take a location, so the scenarios' tests point
  /// at this call rather than at their `.feature` lines. Their groups keep
  /// their `.feature` locations.
  void declare() {
    if (options.world == null) {
      _declare<FlutterWorld>(DefaultFlutterWorld.new);
    } else {
      _declare<W>(null);
    }
  }

  void _declare<V extends Object>(V Function()? defaultWorld) {
    var completedBody = false;
    declareCucumberSuite<V>(
      options,
      defaultWorld: defaultWorld,
      retryGuard: () {
        final reset = resetForRetry;
        if (reset == null) {
          throw ArgumentError(
            'Widget retries require resetForRetry. '
            'Disable retry or explicitly reset shared application state.',
          );
        }
        return Before(
          (Scenario scenario) async {
            if (scenario.attempt == 0) return;
            final tester = currentTester!;
            await tester.pumpWidget(const SizedBox.shrink());
            throwTakenException();
            await reset(tester);
          },
          name: 'Reset widget state before retry',
          order: -0x8000000000000000,
        );
      },
      registerHostFailures: (report) {
        // Install before the binding snapshots its invariants and restore
        // after it reports pending timers and other post-body exceptions.
        setUp(() {
          final previous = reportTestException;
          reportTestException = (details, description) {
            if (completedBody) {
              report(
                FlutterError(
                  'Widget test "$description": ${details.exceptionAsString()}',
                ),
                details.stack ?? StackTrace.current,
              );
            }
            previous(details, description);
          };
          addTearDown(() {
            completedBody = false;
            reportTestException = previous;
          });
        });
      },
      // testWidgets cannot take the scenario's location.
      declareScenario: (name, body, {required location, tags, timeout}) =>
          testWidgets(
            name,
            (tester) async {
              await runWithTester(tester, body);
              completedBody = true;
            },
            tags: tags,
            timeout: timeout,
            retry: 0,
          ),
      afterUserCode: throwTakenException,
    );
  }
}
