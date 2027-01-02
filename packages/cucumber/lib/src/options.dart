import 'package:cucumber_core/engine.dart';
import 'package:test/test.dart' show Timeout;

/// The options of a Cucumber suite (design §4.8, ADR-0012).
///
/// [W] is inferred from [world] and preserved by [CucumberOptionsMerge.merge].
/// An options value is immutable. Every field is optional: `null` means "not
/// set here", so values can be layered with [CucumberOptionsMerge.merge]. Unset fields fall back
/// to the configuration files, the environment and the built-in defaults
/// (design §4.9):
///
/// > built-in defaults < code < `cucumber.yaml` profile(s) < `CUCUMBER_*`
/// > environment variables
///
/// ```dart
/// final base = CucumberOptions(glue: shopGlue, world: ShopWorld.new);
///
/// void main() => CucumberSuite(
///   base.merge(CucumberOptions(features: ['features/checkout/'])),
/// ).declare();
/// ```
final class CucumberOptions<W extends Object> {
  /// Creates options. Lists and maps are copied.
  ///
  /// - [glue]: steps, hooks and types, in definition order. Code only.
  /// - [world]: creates the World synchronously for each scenario attempt.
  ///   Use a `Before` hook for async setup. Code only.
  /// - [features]: feature locations: directories (searched recursively for
  ///   `*.feature`), globs, files and `path:line[:line]`, relative to the
  ///   package root. Default: `['features/']`.
  /// - [tags]: a Cucumber tag expression selecting scenarios.
  /// - [names]: regular expressions, one of which must match a scenario's
  ///   name.
  /// - [retry]: extra attempts for FAILED scenarios. Default: 0.
  /// - [order]: `defined` (default), `reverse`, `random` or `random:<seed>`.
  /// - [dryRun]: report the steps without running any user code.
  /// - [failOnEmpty]: fail declaration if no scenarios are selected. By
  ///   default, fail only if discovery found no feature files.
  /// - [worldParameters]: JSON-like values exposed as `World.parameters`.
  /// - [plugins]: `'message:<path>'` (NDJSON), `'html:<path>'` (HTML report),
  ///   or `'summary'` (printed when the suite ends). Paths
  ///   are relative to the package root. Under `dart test`, `message:` and
  ///   `html:` reports are merged from every suite of the run that writes
  ///   them (design §8.4).
  /// - [observers]: code-only [Plugin] instances, independent of [plugins].
  /// - [suiteName]: the name of this suite's report part, and the `workerId`
  ///   of its test cases in merged reports. Default: the test file's path
  ///   relative to `test/`, without `.dart`.
  /// - [profile]: `cucumber.yaml` profile(s) to apply, comma separated.
  /// - [mapTags]: whether Gherkin tags become `package:test` tags. Default:
  ///   `true`.
  /// - [scenarioTimeout]: the `package:test` timeout of one attempt of a
  ///   scenario. The test's timeout is this times `retry + 1`.
  CucumberOptions({
    List<Glue>? glue,
    this.world,
    List<String>? features,
    this.tags,
    List<String>? names,
    this.retry,
    this.order,
    this.dryRun,
    this.failOnEmpty,
    Map<String, Object?>? worldParameters,
    List<String>? plugins,
    List<Plugin>? observers,
    this.suiteName,
    this.profile,
    this.mapTags,
    this.scenarioTimeout,
  }) : glue = _list(glue),
       features = _list(features),
       names = _list(names),
       worldParameters = worldParameters == null
           ? null
           : copyWorldParameters(worldParameters, readOnly: true),
       plugins = _list(plugins),
       observers = _list(observers);

  static List<T>? _list<T>(List<T>? list) =>
      list == null ? null : List.unmodifiable(list);

  /// The glue: steps, hooks and types, in definition order.
  final List<Glue>? glue;

  /// Creates the World for each scenario attempt.
  final W Function()? world;

  /// Feature locations: directories, globs, files and `path:line[:line]`.
  final List<String>? features;

  /// A Cucumber tag expression selecting scenarios.
  final String? tags;

  /// Regular expressions, one of which must match a scenario's name.
  final List<String>? names;

  /// Extra attempts for FAILED scenarios.
  final int? retry;

  /// `defined`, `reverse`, `random` or `random:<seed>`.
  final String? order;

  /// Whether to report the steps without running any user code.
  final bool? dryRun;

  /// Whether to reject an empty selection before native test filtering.
  final bool? failOnEmpty;

  /// JSON-like values exposed as `World.parameters`.
  final Map<String, Object?>? worldParameters;

  /// Report specifications, replaceable by a profile or the environment.
  final List<String>? plugins;

  /// Suite-owned observers. Each instance owns its individual output.
  /// An explicit list in [CucumberOptionsMerge.merge] replaces the list, including an empty list.
  final List<Plugin>? observers;

  /// The name of this suite's report part.
  final String? suiteName;

  /// `cucumber.yaml` profile(s) to apply, comma separated.
  final String? profile;

  /// Whether Gherkin tags become `package:test` tags.
  final bool? mapTags;

  /// The `package:test` timeout of one attempt of a scenario.
  final Timeout? scenarioTimeout;

  // Check just the factory against the actual receiver type. A covariant
  // parameter of type CucumberOptions<W> would reject even factory-free
  // settings when a helper sees CucumberOptions<Shop> as CucumberOptions<Object>.
  CucumberOptions<W> _merge(CucumberOptions<Object> other) {
    final factory = other.world ?? world;
    if (factory is! W Function()?) {
      throw ArgumentError.value(factory, 'world', 'Expected a factory for $W');
    }
    return CucumberOptions<W>(
      glue: other.glue ?? glue,
      world: factory,
      features: other.features ?? features,
      tags: andTags(tags, other.tags),
      names: other.names ?? names,
      retry: other.retry ?? retry,
      order: other.order ?? order,
      dryRun: other.dryRun ?? dryRun,
      failOnEmpty: other.failOnEmpty ?? failOnEmpty,
      worldParameters: _mergeParameters(worldParameters, other.worldParameters),
      plugins: other.plugins ?? plugins,
      observers: other.observers ?? observers,
      suiteName: other.suiteName ?? suiteName,
      profile: other.profile ?? profile,
      mapTags: other.mapTags ?? mapTags,
      scenarioTimeout: other.scenarioTimeout ?? scenarioTimeout,
    );
  }

  /// Copies these settings with a new World factory and inferred World type.
  /// Hosts can supply a default without widening the type of user factories.
  CucumberOptions<T> withWorld<T extends Object>(T Function() factory) =>
      CucumberOptions<T>(
        glue: glue,
        world: factory,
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
      );

  @override
  String toString() {
    final fields = {
      if (glue != null) 'glue': '${glue!.length} values',
      if (world != null) 'world': world.runtimeType,
      'features': ?features,
      'tags': ?tags,
      'names': ?names,
      'retry': ?retry,
      'order': ?order,
      'dryRun': ?dryRun,
      'failOnEmpty': ?failOnEmpty,
      if (worldParameters != null) 'worldParameters': '<redacted>',
      'plugins': ?plugins,
      if (observers != null) 'observers': observers!.length,
      'suiteName': ?suiteName,
      'profile': ?profile,
      'mapTags': ?mapTags,
      'scenarioTimeout': ?scenarioTimeout,
    };
    return 'CucumberOptions(${[for (final e in fields.entries) '${e.key}: ${e.value}'].join(', ')})';
  }
}

/// Type-safe composition of options, including shared settings.
extension CucumberOptionsMerge<W extends Object> on CucumberOptions<W> {
  /// Returns these options refined by [other]. Scalars and lists replace
  /// existing values, tags combine with `and`, and World parameters merge
  /// recursively by key. The receiver retains its World type.
  ///
  /// A wider reference can supply settings for any World. A replacement
  /// factory incompatible with the original World throws [ArgumentError].
  /// Use [CucumberOptions.withWorld] to change the World type explicitly.
  CucumberOptions<W> merge(CucumberOptions<W> other) => _merge(other);
}

/// Combines two tag expressions with `and`. Blank expressions are ignored.
String? andTags(String? a, String? b) {
  final left = a?.trim() ?? '';
  final right = b?.trim() ?? '';
  if (left.isEmpty) return right.isEmpty ? null : right;
  if (right.isEmpty) return left;
  return '($left) and ($right)';
}

Map<String, Object?>? _mergeParameters(
  Map<String, Object?>? base,
  Map<String, Object?>? other,
) {
  if (base == null) return other;
  if (other == null) return base;
  final result = <String, Object?>{...base};
  for (final MapEntry(:key, :value) in other.entries) {
    final existing = result[key];
    result[key] =
        existing is Map<String, Object?> && value is Map<String, Object?>
        ? _mergeParameters(existing, value)
        : value;
  }
  return result;
}
