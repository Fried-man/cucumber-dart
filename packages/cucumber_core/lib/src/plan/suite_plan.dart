import 'dart:async';

import 'package:cucumber_messages/cucumber_messages.dart' as messages;

import '../filter/pickle_filter.dart';
import '../filter/pickle_order.dart';
import '../gherkin/source_loader.dart';
import '../glue/glue.dart';
import '../glue/support_code_library.dart';
import '../runtime/errors.dart';
import '../runtime/ids.dart';
import '../runtime/message_bus.dart';
import '../runtime/platform.dart';
import '../runtime/plugin.dart';
import '../runtime/results.dart';
import '../runtime/snippets.dart';
import '../runtime/test_case_assembler.dart';
import '../runtime/test_case_runner.dart';
import '../world/parameters.dart';
import '../world/world.dart';
import 'plan_nodes.dart';

/// Options for a run, resolved by the host from code, files and the
/// environment.
final class RunOptions {
  /// Creates run options.
  const RunOptions({
    this.tags,
    this.names = const [],
    this.lines = const {},
    this.order = PickleOrder.defined,
    this.retry = 0,
    this.attemptTimeout,
    this.dryRun = false,
    this.worldParameters = const {},
  });

  /// A tag expression selecting pickles.
  final String? tags;

  /// Regular expressions, one of which must match a pickle's name.
  final List<String> names;

  /// Lines selecting pickles, per feature file URI. A line can identify a
  /// feature, rule, scenario, step, examples section or example row.
  final Map<String, Set<int>> lines;

  /// The order in which pickles run.
  final PickleOrder order;

  /// Extra attempts for FAILED test cases.
  final int retry;

  /// Optional deadline covering all hooks and steps in one attempt.
  final Duration? attemptTimeout;

  /// Whether to report steps without running any user code.
  final bool dryRun;

  /// The world parameters (JSON-like values).
  final Map<String, Object?> worldParameters;

  RunOptions _snapshot() => RunOptions(
    tags: tags,
    names: List.unmodifiable(names),
    lines: Map.unmodifiable({
      for (final entry in lines.entries)
        entry.key: Set<int>.unmodifiable(entry.value),
    }),
    order: order,
    retry: retry,
    attemptTimeout: attemptTimeout,
    dryRun: dryRun,
    worldParameters: copyWorldParameters(worldParameters, readOnly: true),
  );
}

/// A suite ready to run: parsed features, loaded glue, and the selected
/// pickles arranged in a tree that hosts declare.
///
/// Creating a plan is synchronous, so hosts can declare tests from it
/// immediately. Messages are buffered until [start]:
///
/// 1. [start] emits the buffered static messages, `testRunStarted`, and runs
///    the `BeforeAll` hooks.
/// 2. [runPickle] runs one pickle (with retries) and returns its result.
/// 3. [finish] runs the `AfterAll` hooks, emits `testRunFinished` and closes
///    the plugins.
///
/// If [start] is never called, [finish] closes the plugins without emitting
/// anything. Always await [finish] during teardown, even when a test throws.
/// A finished plan cannot be reused for another run.
final class SuitePlan {
  SuitePlan._({
    required this.children,
    required this.pickles,
    required this.parseErrors,
    required this.features,
    required this.options,
    required MessageBus bus,
    required IdScheme ids,
    required TestCaseRunner runner,
    required TestCaseAssembler assembler,
  }) : _testRun = TestRunImpl(copyWorldParameters(options.worldParameters)),
       _bus = bus,
       _ids = ids,
       _runner = runner,
       _assembler = assembler;

  /// Parses [features], loads [glue], selects and orders pickles, and plans
  /// the run.
  ///
  /// - [world] creates a World synchronously for each scenario attempt; a
  ///   [DefaultWorld] is used when omitted. Do async setup in a `Before` hook.
  ///   A Future-returning factory throws [ArgumentError] at declaration, or
  ///   fails the attempt if the Future is hidden behind a broader return type.
  /// - [features] must have distinct URIs, even for identical contents.
  /// - [plugins] receive the messages.
  /// - [platform] supplies the clock and `meta` facts.
  /// - [ids] allocates message IDs (default: deterministic static IDs and
  ///   random dynamic ones).
  /// - [afterUserCode] is called after each step and hook body (scenario,
  ///   step and test-run hooks) that returns normally, in the same guarded
  ///   zone and context. If it throws, that step or hook fails with the
  ///   error, as if the body had thrown it. Hosts use it to surface errors
  ///   that their framework catches outside the user code's zone, such as
  ///   the exceptions Flutter reports during a widget test.
  ///
  /// Throws a `GlueException` for invalid glue and an [ArgumentError] for
  /// invalid options. Feature syntax errors are collected in [parseErrors]
  /// so a host can report each failing file alongside the runnable tests.
  static SuitePlan create<W extends Object>({
    required Iterable<FeatureSource> features,
    required List<Glue> glue,
    W Function()? world,
    RunOptions options = const RunOptions(),
    List<Plugin> plugins = const [],
    CucumberPlatform platform = const CucumberPlatform(),
    IdScheme? ids,
    FutureOr<void> Function()? afterUserCode,
  }) {
    if (world == null) {
      return _create<DefaultWorld>(
        features,
        glue,
        DefaultWorld.new,
        options,
        plugins,
        platform,
        ids ?? IdScheme.deterministic(),
        afterUserCode,
      );
    }
    // Never is a subtype of Future too. A synchronous throwing factory
    // must still be invoked per attempt and reported as a creation failure.
    if (world is Future<Object?> Function() && world is! Never Function()) {
      throw ArgumentError.value(world, 'world', asyncWorldError);
    }
    return _create<W>(
      features,
      glue,
      world,
      options,
      plugins,
      platform,
      ids ?? IdScheme.deterministic(),
      afterUserCode,
    );
  }

  static SuitePlan _create<W extends Object>(
    Iterable<FeatureSource> sources,
    List<Glue> glue,
    W Function() world,
    RunOptions requestedOptions,
    List<Plugin> plugins,
    CucumberPlatform platform,
    IdScheme ids,
    FutureOr<void> Function()? afterUserCode,
  ) {
    final options = requestedOptions._snapshot();
    if (options.retry < 0) {
      throw ArgumentError.value(options.retry, 'retry', 'Must not be negative');
    }
    final filter = PickleFilter(
      tags: options.tags,
      names: options.names,
      lines: options.lines,
    );
    final bus = MessageBus(plugins)
      ..emit(messages.Envelope(meta: platform.meta()));

    final features = SourceLoader(ids).loadAll(sources);
    final parseErrors = <ParseErrorNode>[];
    final selected = <PickleNode>[];
    for (final feature in features) {
      feature.envelopes.forEach(bus.emit);
      if (feature.hasParseErrors) {
        parseErrors.add(buildParseErrorNode(feature.uri, feature.parseErrors));
      }
      for (final pickle in feature.pickles) {
        if (filter.matches(pickle, feature.index)) {
          selected.add(buildPickleNode(pickle, feature.index));
        }
      }
    }

    final library = SupportCodeLibrary.load<W>(glue, ids: ids);
    library.envelopes.forEach(bus.emit);

    final ordered = options.order.apply(selected);
    final runner = TestCaseRunner(
      library: library,
      bus: bus,
      ids: ids,
      platform: platform,
      worldFactory: world,
      snippets: SnippetGenerator(
        library.parameterTypes,
        worldTypeName: library.worldTypeName,
      ),
      retry: options.retry,
      attemptTimeout: options.attemptTimeout,
      dryRun: options.dryRun,
      afterUserCode: afterUserCode,
    );
    return SuitePlan._(
      children: List.unmodifiable([...parseErrors, ...buildPlanTree(ordered)]),
      pickles: List.unmodifiable(ordered),
      parseErrors: List.unmodifiable(parseErrors),
      features: List.unmodifiable(features),
      options: options,
      bus: bus,
      ids: ids,
      runner: runner,
      assembler: TestCaseAssembler(library, ids),
    );
  }

  /// The top-level nodes: parse errors, then features (in run order).
  final List<PlanNode> children;

  /// The selected pickles, in run order.
  final List<PickleNode> pickles;

  /// The feature files that failed to parse.
  final List<ParseErrorNode> parseErrors;

  /// Every parsed feature file, in discovery order.
  final List<LoadedFeature> features;

  /// The run options.
  /// Collections are frozen at creation, including nested World parameters.
  final RunOptions options;

  final MessageBus _bus;
  final IdScheme _ids;
  final TestCaseRunner _runner;
  final TestCaseAssembler _assembler;

  Future<void>? _starting;
  bool _started = false;
  String? _testRunStartedId;
  final TestRunImpl _testRun;
  bool _beforeAllFailed = false;
  bool _success = true;
  Object? _internalError;
  StackTrace? _internalStackTrace;
  final List<TestCaseResult> _results = [];
  late final Set<PickleNode> _selected = Set<PickleNode>.identity()
    ..addAll(pickles);
  final Set<PickleNode> _running = {};
  final Set<PickleNode> _interrupted = {};
  final List<StepResult> _hookResults = [];
  Future<TestRunResult>? _finishing;

  /// Whether [start] has been called.
  bool get isStarted => _starting != null;

  /// Whether a `BeforeAll` hook failed, in which case no pickle runs.
  bool get beforeAllFailed => _beforeAllFailed;

  /// The results of the `BeforeAll` hooks (and, after [finish], the
  /// `AfterAll` hooks).
  List<StepResult> get hookResults => List.unmodifiable(_hookResults);

  /// Starts the run: delivers the buffered messages, emits `testRunStarted`
  /// and runs the `BeforeAll` hooks. Calls share one future until [finish]
  /// is requested. Starting a closing or finished plan throws [StateError].
  Future<void> start() {
    if (_finishing != null) throw StateError('The run has finished.');
    if (_starting case final started?) return started;
    // Synchronous observers can inspect or re-enter the plan during replay.
    final pending = Completer<void>();
    _starting = pending.future;
    pending.complete(_start());
    return pending.future;
  }

  Future<void> _start() async {
    await _bus.start();
    final id = _testRunStartedId = _ids.newId();
    _bus.emit(
      messages.Envelope(
        testRunStarted: messages.TestRunStarted(
          id: id,
          timestamp: messages.dateTimeToTimestamp(_runner.platform.now()),
        ),
      ),
    );
    try {
      for (final hook in _runner.library.beforeAllHooks) {
        final result = await _runner.runTestRunHook(hook, _testRun, id);
        _hookResults.add(result);
        if (result.status.isFailure) _beforeAllFailed = true;
      }
    } on Object catch (e, st) {
      _internalError ??= e;
      _internalStackTrace ??= st;
      _beforeAllFailed = true;
    }
    if (_beforeAllFailed) _success = false;
    _started = true;
  }

  /// Runs [node] (starting the run first if needed) and returns its result.
  ///
  /// Use a node from this plan's [pickles] or [children] tree. A node from
  /// another plan throws [ArgumentError], even if its pickle ID matches.
  /// Sequential calls for the same node create separate test cases, each
  /// starting at attempt zero. Both results count toward the run outcome.
  /// Running the same node concurrently or after [finish] throws [StateError].
  ///
  /// If a `BeforeAll` hook failed, nothing runs and the result says why.
  ///
  /// Once the run has started, this only uses futures and microtasks of the
  /// zone it is called in. Test frameworks that run tests in a zone with its
  /// own microtask queue (such as `flutter_test`'s fake-async zone, which
  /// only flushes its own queue) can call it from there.
  Future<TestCaseResult> runPickle(PickleNode node) async {
    if (_finishing != null) throw StateError('The run has finished.');
    if (!_selected.contains(node)) {
      throw ArgumentError.value(node, 'node', 'Not selected by this plan.');
    }
    if (!_running.add(node)) throw StateError('Scenario already running.');
    try {
      return await _runPickle(node);
    } finally {
      _interrupted.remove(node);
      _running.remove(node);
    }
  }

  Future<TestCaseResult> _runPickle(PickleNode node) async {
    // Awaiting the future of start(), which was created in another zone,
    // would continue in that zone's microtask queue.
    if (!_started) await start();
    if (_finishing != null) {
      throw StateError('The run has finished.');
    }
    if (_interrupted.contains(node)) {
      return TestCaseResult.notRun(node.pickle, 'Interrupted during startup.');
    }
    if (_beforeAllFailed) {
      return TestCaseResult.notRun(
        node.pickle,
        'Not run because a BeforeAll hook failed.',
      );
    }
    try {
      final testCase = _assembler.assemble(
        node.pickle,
        index: node.index,
        testRunStartedId: _testRunStartedId,
      );
      final result = await _runner.run(
        testCase,
        interrupted: () => _interrupted.contains(node),
        worldParameters: _testRun.parameters,
      );
      if (_finishing == null && result.ran) _results.add(result);
      if (result.isFailure) _success = false;
      return result;
    } on Object catch (e, st) {
      _runner.abort(node.pickle, e, st);
      _internalError ??= e;
      _internalStackTrace ??= st;
      _success = false;
      rethrow;
    }
  }

  /// Records a failure observed by the host after the scenario body returned.
  /// Completed steps remain immutable; the run carries the host exception.
  void recordHostFailure(Object error, StackTrace stack) {
    if (_finishing != null) throw StateError('The run has finished.');
    _internalError ??= error;
    _internalStackTrace ??= stack;
    _success = false;
  }

  /// Stops a case abandoned by a native test timeout or interrupted host.
  /// A node that is not currently running is ignored.
  ///
  /// The run fails. Before the first attempt the case returns a not-run
  /// result. An interrupted attempt fails and no further attempt starts.
  /// Already running Dart code may continue; completed events are final.
  /// Cancellation applies only to this invocation of [runPickle].
  void abortPickle(PickleNode node) {
    if (!_running.contains(node)) return;
    _interrupted.add(node);
    final error = StateError('Scenario "${node.displayName}" was interrupted.');
    final stack = StackTrace.current;
    _internalError ??= error;
    _internalStackTrace ??= stack;
    _success = false;
    _runner.abort(node.pickle, error, stack);
  }

  /// Finishes the run: runs the `AfterAll` hooks, emits `testRunFinished` and
  /// closes the plugins. Calling it again returns the same future.
  ///
  /// Wait for all scenario bodies before calling this. Any still running
  /// are treated as interrupted and fail the run.
  Future<TestRunResult> finish() {
    if (_finishing case final finished?) return finished;
    // Aborting active cases can synchronously deliver terminal events.
    final pending = Completer<TestRunResult>();
    _finishing = pending.future;
    pending.complete(_finish());
    return pending.future;
  }

  Future<TestRunResult> _finish() async {
    try {
      await _finishRun();
    } finally {
      await _bus.close();
    }
    final errors = _bus.errors;
    return TestRunResult(
      success: _success && errors.isEmpty,
      testCases: List.unmodifiable(_results),
      hooks: List.unmodifiable(_hookResults),
      error: _internalError ?? errors.firstOrNull?.error,
      pluginErrors: errors,
    );
  }

  Future<void> _finishRun() async {
    _running.forEach(abortPickle);
    if (parseErrors.isNotEmpty) _success = false;
    if (_starting == null) return;
    await _starting;
    for (final hook in _runner.library.afterAllHooks) {
      try {
        final result = await _runner.runTestRunHook(
          hook,
          _testRun,
          _testRunStartedId!,
        );
        _hookResults.add(result);
        if (result.status.isFailure) _success = false;
      } on Object catch (e, st) {
        _internalError ??= e;
        _internalStackTrace ??= st;
      }
    }
    await _bus.flush();
    final asynchronousFailure = _runner.lateFailure ?? _bus.errors.firstOrNull;
    _internalError ??= asynchronousFailure?.error;
    _internalStackTrace ??= asynchronousFailure?.stackTrace;
    final error = _internalError;
    if (error != null) _success = false;
    _bus.emit(
      messages.Envelope(
        testRunFinished: messages.TestRunFinished(
          success: _success,
          timestamp: messages.dateTimeToTimestamp(_runner.platform.now()),
          testRunStartedId: _testRunStartedId,
          message: error == null
              ? null
              : errorMessage(error, _internalStackTrace),
          exception: error == null
              ? null
              : exceptionMessage(error, _internalStackTrace),
        ),
      ),
    );
  }
}

/// Runs a [SuitePlan] directly, one pickle after another. Used by the
/// compatibility kit harness and future command-line runners.
final class SerialHost {
  /// Creates a serial host.
  const SerialHost();

  /// Runs every pickle of [plan] and returns the run's result.
  Future<TestRunResult> run(SuitePlan plan) async {
    final TestRunResult result;
    try {
      await plan.start();
      for (final pickle in plan.pickles) {
        if (plan.beforeAllFailed) break;
        await plan.runPickle(pickle);
      }
    } finally {
      result = await plan.finish();
    }
    return result;
  }
}
