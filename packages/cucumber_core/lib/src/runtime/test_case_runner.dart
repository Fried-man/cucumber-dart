import 'dart:async';

import 'package:cucumber_messages/cucumber_messages.dart' as messages;

import '../data/data_table.dart';
import '../data/doc_string.dart';
import '../data/table_converter.dart' show ConversionException;
import '../exceptions.dart';
import '../glue/definitions.dart';
import '../glue/function_shapes.g.dart' show acceptsAt;
import '../glue/glue.dart';
import '../glue/support_code_library.dart';
import '../status.dart';
import '../world/context.dart';
import '../world/parameters.dart';
import '../world/scenario.dart';
import '../world/world.dart';
import 'errors.dart';
import 'ids.dart';
import 'message_bus.dart';
import 'platform.dart';
import 'results.dart';
import 'snippets.dart';
import 'test_case_assembler.dart';
import 'user_code_runner.dart';

/// Thrown when a step body cannot be called with a step's arguments.
final class StepArityException implements Exception {
  /// Creates an exception with [message].
  StepArityException(this.message);

  /// What does not fit.
  final String message;

  @override
  String toString() => message;
}

/// Thrown when a parameter type transformer returns a value of the wrong
/// type.
final class TransformerResultException implements Exception {
  /// Creates an exception with [message].
  TransformerResultException(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// Runs test cases: attempts, World lifecycle, status rules, step hooks,
/// retries and suggestions (design §3.3, §5).
final class TestCaseRunner {
  /// Creates a runner.
  TestCaseRunner({
    required this.library,
    required this.bus,
    required this.ids,
    required this.platform,
    required this.worldFactory,
    required this.snippets,
    this.retry = 0,
    this.attemptTimeout,
    this.dryRun = false,
    this.afterUserCode,
  }) : _userCode = UserCodeRunner(platform);

  /// The glue.
  final SupportCodeLibrary library;

  /// Where messages go.
  final MessageBus bus;

  /// The ID scheme.
  final IdScheme ids;

  /// The platform.
  final CucumberPlatform platform;

  /// Creates a World for each attempt.
  final Object Function() worldFactory;

  /// Generates snippets for undefined steps.
  final SnippetGenerator snippets;

  /// How many extra attempts FAILED test cases get.
  final int retry;

  /// Deadline for each attempt, independent of the host watchdog.
  final Duration? attemptTimeout;

  final _active = <messages.Pickle, _AttemptContext>{};

  /// Terminalize synchronously even if the host stopped pumping the test zone.
  void abort(messages.Pickle pickle, Object error, StackTrace stack) {
    final context = _active.remove(pickle);
    if (context == null) return;
    context.stop(error, stack);
    context.active = false;
    final step = context.currentStepId;
    if (step != null) {
      bus.emit(
        messages.Envelope(
          testStepFinished: messages.TestStepFinished(
            testCaseStartedId: context.testCaseStartedId,
            testStepId: step,
            testStepResult: _Outcome.failed(
              Duration.zero,
              error,
              stack,
            ).toMessage('${pickle.uri}:${pickle.location?.line ?? 1}'),
            timestamp: _now(),
          ),
        ),
      );
    }
    bus.emit(
      messages.Envelope(
        testCaseFinished: messages.TestCaseFinished(
          testCaseStartedId: context.testCaseStartedId,
          timestamp: _now(),
          willBeRetried: false,
        ),
      ),
    );
  }

  /// Whether to skip all user code (design §5.6).
  final bool dryRun;

  /// Called after each step and hook body that returns normally, in the same
  /// zone and context; if it throws, the step or hook fails with that error
  /// (see `SuitePlan.create`).
  final FutureOr<void> Function()? afterUserCode;

  final UserCodeRunner _userCode;

  AsyncError? _lateFailure;

  /// First uncaught failure reported after its invocation had completed.
  AsyncError? get lateFailure => _lateFailure;

  void _reportLate(Object error, StackTrace stack) {
    if (bus.isClosed) {
      Zone.current.handleUncaughtError(error, stack);
      return;
    }
    _lateFailure ??= AsyncError(error, stack);
  }

  Future<UserCodeResult> _invoke(
    _AttemptContext context,
    Duration? timeout,
    FutureOr<void> Function() body,
  ) async {
    // Each invocation inherits a stable step ID, even across timers that
    // outlive it. The attempt's currentStepId will have advanced by then.
    final id = context.currentStepId;
    final stopped = context.stopped;
    if (stopped != null) {
      return UserCodeResult(Duration.zero, stopped.error, stopped.stackTrace);
    }
    try {
      return await runZoned(
        () => _userCode.run(
          body,
          context: context,
          onStart: (cancel) => context.cancel = cancel,
          timeout: timeout,
          onLateError: (error, stack) {
            _reportLate(error, stack);
            if (!bus.isClosed) {
              context.lateError(error, stack);
            }
          },
        ),
        zoneValues: {context: id},
      );
    } finally {
      context.cancel = null;
    }
  }

  /// Runs [returned] (what a step or hook body returned) to completion, then
  /// [afterUserCode].
  Future<void> _complete(Object? returned) async {
    if (returned is Future<Object?>) await returned;
    // Cancellation completes the runner, not the user's future. A late
    // completion must not inspect the host (possibly already on a retry).
    final context = currentContext;
    if (context is _AttemptContext &&
        (!context.active || context.stopped != null)) {
      return;
    }
    final after = afterUserCode;
    if (after != null) await after();
  }

  messages.Timestamp _now() => messages.dateTimeToTimestamp(platform.now());

  /// Runs [testCase] with [worldParameters] (deep-copied for each attempt).
  Future<TestCaseResult> run(
    AssembledTestCase testCase, {
    required bool Function() interrupted,
    Map<String, Object?> worldParameters = const {},
  }) async {
    bus.emit(messages.Envelope(testCase: testCase.message));
    if (interrupted()) {
      return TestCaseResult.notRun(
        testCase.pickle,
        'Interrupted before start.',
      );
    }
    var attempt = 0;
    while (true) {
      final result = await _runAttempt(testCase, attempt, worldParameters);
      if (!result.willBeRetried || interrupted()) {
        return TestCaseResult(
          pickle: testCase.pickle,
          status: result.status,
          attempts: attempt + 1,
          steps: List.unmodifiable(result.steps),
        );
      }
      attempt++;
    }
  }

  Future<_AttemptResult> _runAttempt(
    AssembledTestCase testCase,
    int attempt,
    Map<String, Object?> worldParameters,
  ) async {
    final pickle = testCase.pickle;
    final testCaseStartedId = ids.newId();
    final context = _AttemptContext(
      bus: bus,
      platform: platform,
      testCaseStartedId: testCaseStartedId,
      parameters: copyWorldParameters(worldParameters),
    );
    _active[pickle] = context;
    final timeout = attemptTimeout;
    if (timeout != null) {
      final stack = StackTrace.current;
      context.deadline = Timer(timeout, () {
        context.stop(
          TimeoutException('Scenario attempt timed out', timeout),
          stack,
        );
      });
    }
    final scenario = _ScenarioImpl(pickle, attempt, context);
    context.scenario = scenario;

    bus.emit(
      messages.Envelope(
        testCaseStarted: messages.TestCaseStarted(
          attempt: attempt,
          id: testCaseStartedId,
          testCaseId: testCase.message.id,
          timestamp: _now(),
        ),
      ),
    );

    Object? world;
    Object? worldError;
    StackTrace? worldStackTrace;
    try {
      if (context.active && !dryRun) {
        final created = runInContext(context, worldFactory);
        if (created is Future<Object?>) {
          // An Object-returning factory can hide an async implementation.
          // Consume its eventual error without blocking on an invalid World.
          created.ignore();
          throw StateError(asyncWorldError);
        }
        world = created;
      }
    } on Object catch (e, st) {
      worldError = e;
      worldStackTrace = st;
      if (context.active) {
        context._emitAttachment(
          'World creation failed: ${errorMessage(e, st)}',
          mediaType: _AttemptContext._worldErrorType,
        );
      }
    }

    var skipRest = false;
    var hasFailure = false;
    final results = <StepResult>[];
    _AttemptResult interrupted([TestStepPlan? step]) {
      final stopped = context.stopped!;
      results.add(
        _Outcome.failed(
          Duration.zero,
          stopped.error,
          stopped.stackTrace,
        ).toResult(
          step == null ? 'Scenario interrupted' : _describe(step),
          pickle.uri,
          isHook: step?.hook != null,
        ),
      );
      return _AttemptResult(Status.failed, results, false);
    }

    if (!context.active) return interrupted();
    for (final step in testCase.steps) {
      context.currentStepId = step.id;
      bus.emit(
        messages.Envelope(
          testStepStarted: messages.TestStepStarted(
            testCaseStartedId: testCaseStartedId,
            testStepId: step.id,
            timestamp: _now(),
          ),
        ),
      );

      if (!context.active) return interrupted(step);
      final _Outcome outcome;
      final hook = step.hook;
      if (worldError != null && !hasFailure) {
        outcome = _Outcome.failed(Duration.zero, worldError, worldStackTrace);
      } else if (hook != null) {
        final isBefore = hook.kind == HookKind.before;
        if (dryRun || world == null || (isBefore && (skipRest || hasFailure))) {
          outcome = _Outcome.skipped();
        } else {
          outcome = await _runHook(hook, world, scenario, context, scenario);
        }
      } else {
        outcome = await _runPickleStep(
          step,
          world,
          scenario,
          context,
          skipRest: skipRest,
          hasFailure: hasFailure,
        );
      }

      if (!context.active) return interrupted(step);
      final location = hook != null
          ? '${hook.glue.source ?? hook.glue}'
          : '${pickle.uri}:${step.gherkinStep?.location.line ?? pickle.location?.line ?? 0}';
      final isAfterHook = hook != null && hook.kind == HookKind.after;
      if (outcome.status == Status.skipped &&
          outcome.explicit &&
          !hasFailure &&
          !isAfterHook) {
        skipRest = true;
      }
      if (outcome.status.isFailure) hasFailure = true;
      scenario._record(outcome);

      context.currentStepId = null;
      bus.emit(
        messages.Envelope(
          testStepFinished: messages.TestStepFinished(
            testCaseStartedId: testCaseStartedId,
            testStepId: step.id,
            testStepResult: outcome.toMessage(location),
            timestamp: _now(),
          ),
        ),
      );
      results.add(
        outcome.toResult(
          worldError != null && results.isEmpty
              ? 'World creation'
              : _describe(step),
          location,
          isHook: hook != null,
        ),
      );
      if (!context.active) return interrupted();
    }

    if (worldError != null && testCase.steps.isEmpty) {
      final failure = _Outcome.failed(
        Duration.zero,
        worldError,
        worldStackTrace,
      );
      scenario._record(failure);
      // Keep the failure available to the host without inventing a Messages
      // test step that was never part of the test case.
      results.add(
        failure.toResult(
          'World creation',
          '${pickle.uri}:${pickle.location?.line ?? 1}',
          isHook: false,
        ),
      );
    }
    final status = scenario.status == Status.unknown
        ? Status.passed
        : scenario.status;
    final willBeRetried = status == Status.failed && attempt < retry;
    context.deadline?.cancel();
    _active.remove(pickle);
    context.active = false;
    bus.emit(
      messages.Envelope(
        testCaseFinished: messages.TestCaseFinished(
          testCaseStartedId: testCaseStartedId,
          timestamp: _now(),
          willBeRetried: willBeRetried,
        ),
      ),
    );
    return _AttemptResult(status, results, willBeRetried);
  }

  String _describe(TestStepPlan step) {
    final hook = step.hook;
    if (hook != null) {
      final kind = hook.kind == HookKind.before ? 'Before' : 'After';
      final name = hook.glue.name;
      return name == null ? '$kind hook' : '$kind hook "$name"';
    }
    final keyword =
        step.gherkinStep?.keyword ??
        '${snippetKeyword(step.pickleStep!.type)} ';
    return '$keyword${step.pickleStep!.text}';
  }

  Future<_Outcome> _runPickleStep(
    TestStepPlan step,
    Object? world,
    _ScenarioImpl scenario,
    _AttemptContext context, {
    required bool skipRest,
    required bool hasFailure,
  }) async {
    final pickleStep = step.pickleStep!;
    if (skipRest) return _Outcome.skipped();
    if (step.matches.length > 1) {
      return _Outcome(
        Status.ambiguous,
        Duration.zero,
        message:
            'Multiple step definitions match "${pickleStep.text}":\n'
            '${step.matches.map((m) => '  ${m.definition.glue} at ${m.definition.glue.source ?? '?'}').join('\n')}',
      );
    }
    if (step.matches.isEmpty) {
      bus.emit(
        messages.Envelope(
          suggestion: messages.Suggestion(
            id: ids.newId(),
            pickleStepId: pickleStep.id,
            snippets: [
              for (final code in snippets.generateAll(pickleStep))
                messages.Snippet(language: 'dart', code: code),
            ],
          ),
        ),
      );
      return _Outcome(
        Status.undefined,
        Duration.zero,
        message: 'Undefined step: "${pickleStep.text}"',
        snippet: snippets.generate(pickleStep),
      );
    }
    if (dryRun || hasFailure) return _Outcome.skipped();

    final stepObject = _StepImpl(scenario, pickleStep, step.gherkinStep);
    final tags = scenario.tags;
    final outcomes = <_Outcome>[];
    for (final hook in library.beforeStepHooks) {
      if (hook.appliesTo(tags)) {
        final guard = await _runHook(
          hook,
          world!,
          stepObject,
          context,
          scenario,
        );
        outcomes.add(guard);
        if (guard.status != Status.passed) break;
      }
    }
    if (outcomes.isEmpty || outcomes.last.status == Status.passed) {
      final outcome = await _invokeStep(
        step.matches.single,
        pickleStep,
        world!,
        context,
      );
      outcomes.add(outcome);
    }
    stepObject
      ..status = outcomes.last.status
      ..error = outcomes.last.error;
    if (context.stopped != null) return _Outcome.fold(outcomes);
    for (final hook in library.afterStepHooks) {
      if (hook.appliesTo(tags)) {
        outcomes.add(
          await _runHook(hook, world!, stepObject, context, scenario),
        );
      }
    }
    // Messages has one result per pickle step. Preserve the original
    // exception for the host and attach any additional cleanup failures.
    for (final failure
        in outcomes.where((o) => o.status == Status.failed).skip(1)) {
      context.attach(
        'Additional failure in "${pickleStep.text}":\n'
        '${errorMessage(failure.error!, failure.stackTrace)}',
        mediaType: 'text/x.cucumber.stacktrace+plain',
      );
    }
    return _Outcome.fold(outcomes);
  }

  Future<_Outcome> _invokeStep(
    StepMatch match,
    messages.PickleStep pickleStep,
    Object world,
    _AttemptContext context,
  ) async {
    final definition = match.definition;
    final multiline = <Object>[];
    final argument = pickleStep.argument;
    if (argument != null) {
      final parts = <(int, Object)>[
        if (argument.dataTable case final table?)
          (
            table.argumentIndex ?? 0,
            DataTable.withConverter([
              for (final row in table.rows)
                [for (final cell in row.cells) cell.value],
            ], library.converter),
          ),
        if (argument.docString case final docString?)
          (
            docString.argumentIndex ?? 0,
            DocString.withConverter(
              docString.content,
              library.converter,
              mediaType: docString.mediaType,
            ),
          ),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      multiline.addAll([for (final p in parts) p.$2]);
    }

    final layout = definition.layoutFor(multiline.length);
    final body = definition.glue.body;
    final arity = definition.arity;
    final result = await _invoke(context, definition.glue.timeout, () async {
      if (layout == null) {
        throw StepArityException(
          '${definition.glue} takes $arity parameters, but the step has '
          '${definition.parameterCount} expression argument'
          '${definition.parameterCount == 1 ? '' : 's'} and '
          '${multiline.length} multiline argument'
          '${multiline.length == 1 ? '' : 's'}'
          '${definition.parameterCount + multiline.length + 1 == arity || definition.parameterCount + multiline.length == arity ? '' : ' (plus an optional World)'}.',
        );
      }
      if (layout.problem case final problem?) {
        // Loading established that another layout works. Only the feature
        // tells us how many multiline arguments are actually present.
        final hint = layout.world
            ? 'Check for a missing data table or doc string.'
            : 'Check for an unexpected data table or doc string.';
        throw StepArityException('${definition.glue}: $problem. $hint');
      }
      final arguments = <Object?>[if (layout.world) world];
      for (final argument in match.arguments) {
        final type = argument.parameterType;
        final value = type == null
            ? argument.group.value
            : await type.transform(argument.group.values, world);
        if (!context.active || context.stopped != null) return;
        if (value == null && (type == null || type.isBuiltIn)) {
          if (!acceptsAt<Null>(body, arguments.length, arity)) {
            throw ConversionException(
              '${definition.glue}: an optional group did not match. '
              'Make step parameter ${arguments.length + 1} nullable.',
            );
          }
        } else if (type != null && !type.witness.accepts(value)) {
          throw TransformerResultException(
            'The transformer of {${type.name}} returned a '
            '${value.runtimeType}, which is not a ${type.witness}.',
          );
        }
        arguments.add(value);
      }
      for (final value in multiline) {
        final index = arguments.length;
        arguments.add(
          value is DataTable
              ? library.converter.tableArgument(body, index, arity, value)
              : library.converter.docStringArgument(
                  body,
                  index,
                  arity,
                  value as DocString,
                ),
        );
        if (!context.active) return;
      }
      await _complete(Function.apply(body, arguments));
    });
    return _Outcome.of(result);
  }

  /// Runs a `BeforeAll` or `AfterAll` [hook] (design §5.4), emitting
  /// `testRunHookStarted`, any attachments, and `testRunHookFinished`.
  Future<StepResult> runTestRunHook(
    HookDefinition hook,
    TestRun testRun,
    String testRunStartedId,
  ) async {
    final id = ids.newId();
    bus.emit(
      messages.Envelope(
        testRunHookStarted: messages.TestRunHookStarted(
          id: id,
          testRunStartedId: testRunStartedId,
          hookId: hook.id,
          timestamp: _now(),
        ),
      ),
    );
    final _Outcome outcome;
    if (dryRun) {
      outcome = _Outcome.skipped();
    } else {
      final context = _TestRunHookContext(bus, platform, id);
      final body = hook.glue.body;
      final result = await _userCode.run(
        () async {
          await _complete(
            Function.apply(
              body,
              hook.layout == HookLayout.none ? const [] : [testRun],
            ),
          );
        },
        context: context,
        timeout: hook.glue.timeout,
        onLateError: _reportLate,
      );
      context.active = false;
      outcome = _Outcome.of(result);
    }
    final location = '${hook.glue.source ?? hook.glue}';
    bus.emit(
      messages.Envelope(
        testRunHookFinished: messages.TestRunHookFinished(
          testRunHookStartedId: id,
          result: outcome.toMessage(location),
          timestamp: _now(),
        ),
      ),
    );
    final kind = hook.kind == HookKind.beforeAll ? 'BeforeAll' : 'AfterAll';
    final name = hook.glue.name;
    return outcome.toResult(
      name == null ? '$kind hook' : '$kind hook "$name"',
      location,
      isHook: true,
    );
  }

  Future<_Outcome> _runHook(
    HookDefinition hook,
    Object world,
    Object contextObject,
    _AttemptContext context,
    _ScenarioImpl scenario,
  ) async {
    final body = hook.glue.body;
    final result = await _invoke(context, hook.glue.timeout, () async {
      await _complete(
        Function.apply(body, switch (hook.layout) {
          HookLayout.none => const [],
          HookLayout.world => [world],
          HookLayout.context => [contextObject],
          HookLayout.worldAndContext => [world, contextObject],
        }),
      );
    });
    return _Outcome.of(result);
  }
}

final class _AttemptResult {
  _AttemptResult(this.status, this.steps, this.willBeRetried);

  final Status status;
  final List<StepResult> steps;
  final bool willBeRetried;
}

/// The result of a step, hook, or step with its step hooks.
final class _Outcome {
  _Outcome(
    this.status,
    this.duration, {
    this.error,
    this.stackTrace,
    this.message,
    this.snippet,
    this.explicit = false,
  });

  _Outcome.skipped() : this(Status.skipped, Duration.zero);

  _Outcome.failed(Duration duration, Object error, StackTrace? stackTrace)
    : this(Status.failed, duration, error: error, stackTrace: stackTrace);

  factory _Outcome.of(UserCodeResult result) {
    final error = result.error;
    return switch (error) {
      null => _Outcome(Status.passed, result.duration),
      PendingException(:final message) => _Outcome(
        Status.pending,
        result.duration,
        error: error,
        stackTrace: result.stackTrace,
        message: message,
      ),
      SkippedException(:final reason) => _Outcome(
        Status.skipped,
        result.duration,
        error: error,
        stackTrace: result.stackTrace,
        message: reason,
        explicit: true,
      ),
      _ => _Outcome.failed(result.duration, error, result.stackTrace),
    };
  }

  /// The worst outcome, with the summed duration.
  factory _Outcome.fold(List<_Outcome> outcomes) {
    var worst = outcomes.first;
    var duration = Duration.zero;
    for (final outcome in outcomes) {
      duration += outcome.duration;
      if (outcome.status.isWorseThan(worst.status)) worst = outcome;
    }
    return _Outcome(
      worst.status,
      duration,
      error: worst.error,
      stackTrace: worst.stackTrace,
      message: worst.message,
      explicit: worst.explicit,
    );
  }

  final Status status;
  final Duration duration;
  final Object? error;
  final StackTrace? stackTrace;
  final String? message;
  final String? snippet;

  /// Whether user code skipped itself (rather than being skipped).
  final bool explicit;

  messages.TestStepResult toMessage(String location) {
    final error = this.error;
    return messages.TestStepResult(
      duration: messages.durationToDurationMessage(duration),
      status: status.toMessage(),
      message: error != null && status == Status.failed
          ? errorMessage(error, stackTrace, gherkinFrame: location)
          : message ?? error?.toString(),
      exception: error == null
          ? null
          : exceptionMessage(error, stackTrace, gherkinFrame: location),
    );
  }

  StepResult toResult(
    String description,
    String location, {
    required bool isHook,
  }) => StepResult(
    status: status,
    duration: duration,
    description: description,
    location: location,
    error: error,
    stackTrace: stackTrace,
    message: message,
    snippet: snippet,
    isHook: isHook,
  );
}

/// The context of a scenario attempt: routes attachments to the current step.
final class _AttemptContext extends ScenarioExecutionContext {
  // Empty scenarios have no TestStepResult to carry a factory failure.
  static const _worldErrorType = 'text/x.cucumber.world-error+plain';

  _AttemptContext({
    required this.bus,
    required this.platform,
    required this.testCaseStartedId,
    required this.parameters,
  });

  final MessageBus bus;
  final CucumberPlatform platform;
  final String testCaseStartedId;

  @override
  final Map<String, Object?> parameters;

  @override
  late final _ScenarioImpl scenario;

  String? currentStepId;
  @override
  bool active = true;
  Timer? deadline;
  AsyncError? stopped;
  void Function(Object, StackTrace)? cancel;

  void stop(Object error, StackTrace stack) {
    deadline?.cancel();
    if (stopped != null) return;
    stopped = AsyncError(error, stack);
    cancel?.call(error, stack);
  }

  @override
  void attach(Object data, {String? mediaType, String? fileName}) {
    if (!active) {
      throw StateError(
        'Cannot attach after scenario "${scenario.name}" has finished.',
      );
    }
    if (mediaType == _worldErrorType) {
      throw ArgumentError.value(
        mediaType,
        'mediaType',
        'Reserved for World failures',
      );
    }
    _emitAttachment(data, mediaType: mediaType, fileName: fileName);
  }

  void _emitAttachment(Object data, {String? mediaType, String? fileName}) {
    final encoded = encodeAttachment(data, mediaType);
    bus.emit(
      messages.Envelope(
        attachment: messages.Attachment(
          body: encoded.body,
          contentEncoding: encoded.encoding,
          mediaType: encoded.mediaType,
          fileName: fileName,
          testCaseStartedId: testCaseStartedId,
          testStepId: Zone.current[this] as String? ?? currentStepId,
          timestamp: messages.dateTimeToTimestamp(platform.now()),
        ),
      ),
    );
  }

  /// Reports an uncaught error that arrived after the user code that caused
  /// it finished, as a stack trace attachment on the originating step.
  void lateError(Object error, StackTrace stackTrace) {
    if (!active) return;
    attach(
      'Uncaught error after the step finished:\n'
      '${errorMessage(error, stackTrace)}',
      mediaType: 'text/x.cucumber.stacktrace+plain',
    );
  }
}

/// The context of a running test-run hook.
final class _TestRunHookContext extends ExecutionContext {
  _TestRunHookContext(this.bus, this.platform, this.testRunHookStartedId);

  final MessageBus bus;
  final CucumberPlatform platform;
  final String testRunHookStartedId;
  bool active = true;

  @override
  void attach(Object data, {String? mediaType, String? fileName}) {
    if (!active) {
      throw StateError('Cannot attach after the test-run hook has finished.');
    }
    final encoded = encodeAttachment(data, mediaType);
    bus.emit(
      messages.Envelope(
        attachment: messages.Attachment(
          body: encoded.body,
          contentEncoding: encoded.encoding,
          mediaType: encoded.mediaType,
          fileName: fileName,
          testRunHookStartedId: testRunHookStartedId,
          timestamp: messages.dateTimeToTimestamp(platform.now()),
        ),
      ),
    );
  }
}

/// The test run passed to `BeforeAll` and `AfterAll` hooks.
final class TestRunImpl implements TestRun {
  /// Creates a test run with [parameters].
  TestRunImpl(this.parameters);

  @override
  final Map<String, Object?> parameters;

  @override
  void attach(Object data, {String? mediaType, String? fileName}) =>
      requireContext(
        'TestRun.attach',
      ).attach(data, mediaType: mediaType, fileName: fileName);

  @override
  void log(String text) => requireContext('TestRun.log').log(text);

  @override
  void link(String url, {String? title}) =>
      requireContext('TestRun.link').link(url, title: title);
}

final class _ScenarioImpl implements Scenario {
  _ScenarioImpl(this._pickle, this.attempt, this._context)
    : tags = List.unmodifiable([for (final t in _pickle.tags) t.name]);

  final messages.Pickle _pickle;
  final _AttemptContext _context;

  @override
  final int attempt;

  @override
  final List<String> tags;

  @override
  Status status = Status.unknown;

  @override
  Object? error;

  void _record(_Outcome outcome) {
    if (outcome.status.isWorseThan(status)) status = outcome.status;
    if (outcome.status == Status.failed) error ??= outcome.error;
  }

  @override
  String get id => _pickle.id;

  @override
  String get name => _pickle.name;

  @override
  String get uri => _pickle.uri;

  @override
  int get line => _pickle.location?.line ?? 0;

  @override
  String get language => _pickle.language;

  @override
  bool get isFailed => status == Status.failed;

  @override
  void attach(Object data, {String? mediaType, String? fileName}) =>
      _context.attach(data, mediaType: mediaType, fileName: fileName);

  @override
  void log(String text) => _context.log(text);

  @override
  void link(String url, {String? title}) => _context.link(url, title: title);

  @override
  String toString() => 'Scenario($name)';
}

final class _StepImpl implements Step {
  _StepImpl(this.scenario, this._pickleStep, this._gherkinStep);

  @override
  final Scenario scenario;

  final messages.PickleStep _pickleStep;
  final messages.Step? _gherkinStep;

  @override
  Status status = Status.unknown;

  @override
  Object? error;

  @override
  String get text => _pickleStep.text;

  @override
  String get keyword => _gherkinStep?.keyword ?? '';

  @override
  int get line => _gherkinStep?.location.line ?? 0;

  @override
  String toString() => 'Step($keyword$text)';
}
