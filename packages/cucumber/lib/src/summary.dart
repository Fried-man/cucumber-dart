import 'package:cucumber_core/engine.dart'
    show Plugin, formatSnippets, snippetKeyword;
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:cucumber_query/cucumber_query.dart';

/// Prints a summary of the run when the suite ends (design §8.2, ADR-0009).
/// Its plugin specification is `summary`.
///
/// The summary is [formatSummaryOf] the messages the plugin received:
/// failures and warnings with their locations, the scenario and step counts,
/// the duration, and the Dart snippets for undefined steps. Under `dart test`
/// it is printed from `tearDownAll`, so the test reporter shows it.
///
/// A suite whose tests are all filtered out never starts its run, so it
/// prints nothing.
final class SummaryPlugin implements Plugin {
  /// Creates a plugin that writes the summary with [output] (default:
  /// [print]).
  SummaryPlugin({void Function(String summary)? output})
    : _output = output ?? print;

  final void Function(String summary) _output;
  _SummaryFormatter? _summary;

  @override
  void onMessage(messages.Envelope envelope) {
    (_summary ??= _SummaryFormatter()).update(envelope);
  }

  @override
  void close() {
    final summary = _summary;
    _summary = null;
    if (summary != null) _output(summary.format());
  }

  @override
  String toString() => 'summary';
}

/// Summarises a single run or merged stream of [envelopes], following
/// cucumber-js's summary formatter (design §8.2):
///
/// ```text
/// Failures:
///
/// 1) Scenario: Shop - failing (attempt 2) # features/shop.feature:12
///    PASSED  Given a shop # features/shop.feature:6
///    FAILED  When a step fails with "boom" # features/shop.feature:14
///              Bad state: boom
///    SKIPPED Then a step passes # features/shop.feature:15
///
/// Warnings:
///
/// 1) Scenario: Shop - failing (attempt 1, retried) # features/shop.feature:12
///    ...
///
/// 5 scenarios (1 failed, 1 undefined, 3 passed)
/// 23 steps (1 failed, 1 undefined, 2 skipped, 19 passed)
/// 0m00.120s (executing steps: 0m00.085s)
///
/// You can implement missing steps with the snippets below:
///
/// Given('an undefined step', () {
///   ...
/// }),
/// ```
///
/// - **Undefined parameter types** come first, as in cucumber-js.
/// - **Failures** are what fails the run (design §5.7): final attempts that
///   ended FAILED, AMBIGUOUS, UNDEFINED or PENDING, and failed test run
///   hooks. Parse errors, interrupted attempts and run-level errors are
///   reported even when there is no failing step.
/// - **Warnings** are the other non-passing scenarios: attempts that will be
///   retried and final attempts that ended SKIPPED.
/// - Each scenario is named with the long naming strategy of
///   `cucumber_query`, located at its `uri:line`, and lists its steps and
///   non-passing hooks.
/// - **Counts** cover final attempts only. Scenarios are counted by their
///   most severe step status, steps are the pickle steps (not hooks), and
///   statuses are listed from the most to the least severe.
/// - **Duration**: the test run, then the sum of all test step durations
///   (retried attempts and hooks included). Left out while the run has not
///   finished.
/// - **Snippets** for undefined steps come from the `suggestion` messages.
///   Each suggestion is presented as one snippet (the other expressions as
///   comments, design §7.5) and duplicates are left out.
///
/// This is a pure function of the messages, so a merged report can reuse it
/// (design §8.4).
String formatSummaryOf(Iterable<messages.Envelope> envelopes) {
  final summary = _SummaryFormatter();
  envelopes.forEach(summary.update);
  return summary.format();
}

typedef _Status = messages.TestStepResultStatus;

/// Statuses in reporting order: the most severe first (cucumber-js), with
/// UNKNOWN (which cucumber-js does not list) last.
const List<_Status> _reportOrder = [
  _Status.failed,
  _Status.ambiguous,
  _Status.undefined,
  _Status.pending,
  _Status.skipped,
  _Status.passed,
  _Status.unknown,
];

/// Statuses that fail the run (design §5.7).
const Set<_Status> _failing = {
  _Status.failed,
  _Status.ambiguous,
  _Status.undefined,
  _Status.pending,
};

const _naming = NamingStrategy.long();

final class _SummaryFormatter {
  final query = Query();
  // Query omits parse errors, step-less attachments and retried starts.
  final _parseErrors = <messages.ParseError>[];
  final _attempts = <messages.TestCaseStarted>[];
  final _worldErrors = <String, String>{};

  void update(messages.Envelope envelope) {
    query.update(envelope);
    if (envelope.parseError case final error?) _parseErrors.add(error);
    if (envelope.testCaseStarted case final start?) _attempts.add(start);
    // The engine reports World setup before any test step. A normal step
    // attachment, even a stack trace, must never change the result.
    if (envelope.attachment case messages.Attachment(
      testCaseStartedId: final id?,
      testStepId: null,
      mediaType: 'text/x.cucumber.stacktrace+plain',
      :final body,
    ) when body.startsWith('World creation failed: ')) {
      _worldErrors[id] = body;
    }
  }

  /// Snippets for undefined steps, in order of first appearance.
  final Set<String> _snippets = {};

  String format() {
    final retried = _retriedAttemptsByTestCaseId();
    final failures = <String>[];
    final warnings = <String>[];
    for (final error in _parseErrors) {
      final location = _sourceLocation(error.source);
      failures.add(
        '${failures.length + 1}) Parse error'
        '${location == null ? '' : ' # $location'}\n'
        '${_indent(error.message, '   ')}',
      );
    }
    final afterAll = <messages.TestRunHookFinished>[];
    for (final hook in query.findAllTestRunHookFinished()) {
      if (!_failing.contains(hook.result.status)) continue;
      if (query.findHookBy(hook)?.type == messages.HookType.afterTestRun) {
        afterAll.add(hook);
      } else {
        failures.add(_formatTestRunHook(failures.length + 1, hook));
      }
    }

    final scenarioCounts = <_Status, int>{};
    final stepCounts = <_Status, int>{};
    for (final attempt in query.findAllTestCaseStarted()) {
      for (final earlier
          in retried.remove(attempt.testCaseId) ??
              const <messages.TestCaseStarted>[]) {
        warnings.add(
          _formatAttempt(warnings.length + 1, earlier, retried: true),
        );
      }
      final status = _statusOf(attempt);
      _increment(scenarioCounts, status);
      for (final (finished, testStep)
          in query.findTestStepFinishedAndTestStepBy(attempt)) {
        if (_isPickleStep(testStep)) {
          _increment(stepCounts, finished.testStepResult.status);
        }
      }
      if (_failing.contains(status)) {
        failures.add(_formatAttempt(failures.length + 1, attempt));
      } else if (status == _Status.unknown) {
        failures.add(
          '${_formatAttempt(failures.length + 1, attempt)}\n   Incomplete scenario',
        );
      } else if (status == _Status.skipped) {
        warnings.add(_formatAttempt(warnings.length + 1, attempt));
      }
    }
    for (final attempts in retried.values) {
      for (final attempt in attempts) {
        warnings.add(
          _formatAttempt(warnings.length + 1, attempt, retried: true),
        );
      }
      failures.add('${failures.length + 1}) Missing final attempt after retry');
    }
    for (final hook in afterAll) {
      failures.add(_formatTestRunHook(failures.length + 1, hook));
    }
    final end = query.findTestRunFinished();
    if (end == null && query.findTestRunStarted() != null) {
      failures.add('${failures.length + 1}) Test run did not finish');
    } else if (end != null && !end.success) {
      final diagnostic = end.message?.trim();
      final detail = diagnostic == null || diagnostic.isEmpty
          ? end.exception?.message ?? end.exception?.type
          : diagnostic;
      if (detail != null || failures.isEmpty) {
        failures.add(
          '${failures.length + 1}) Test run failed'
          '${detail == null ? '' : '\n${_indent(detail, '   ')}'}',
        );
      }
    }

    final sections = [
      ?_formatUndefinedParameterTypes(),
      if (failures.isNotEmpty) 'Failures:\n\n${failures.join('\n\n')}',
      if (warnings.isNotEmpty) 'Warnings:\n\n${warnings.join('\n\n')}',
      [
        _formatCounts('scenario', scenarioCounts),
        _formatCounts('step', stepCounts),
        ?_formatDuration(),
      ].join('\n'),
      if (_snippets.isNotEmpty)
        'You can implement missing steps with the snippets below:\n\n'
            '${_snippets.join('\n\n')}',
    ];
    return sections.join('\n\n');
  }

  /// The attempts that will be retried, in attempt order, by test case ID.
  Map<String, List<messages.TestCaseStarted>> _retriedAttemptsByTestCaseId() {
    final byTestCaseId = <String, List<messages.TestCaseStarted>>{};
    for (final attempt in _attempts) {
      if (query.findTestCaseFinishedBy(attempt)?.willBeRetried ?? false) {
        byTestCaseId.putIfAbsent(attempt.testCaseId, () => []).add(attempt);
      }
    }
    for (final attempts in byTestCaseId.values) {
      attempts.sort((a, b) => a.attempt.compareTo(b.attempt));
    }
    return byTestCaseId;
  }

  /// A successful empty scenario has a finish, no setup error and no steps.
  _Status _statusOf(messages.TestCaseStarted attempt) {
    if (_worldErrors.containsKey(attempt.id)) return _Status.failed;
    final status = query.findMostSevereTestStepResultBy(attempt)?.status;
    if (_failing.contains(status)) return status!;
    if (query.findTestCaseFinishedBy(attempt) == null) return _Status.unknown;
    final planned = query.findTestCaseBy(attempt)?.testSteps.length;
    if (planned != null &&
        query.findTestStepFinishedAndTestStepBy(attempt).length < planned) {
      return _Status.unknown;
    }
    return status ?? _Status.passed;
  }

  static bool _isPickleStep(messages.TestStep testStep) =>
      testStep.pickleStepId?.isNotEmpty ?? false;

  static void _increment(Map<_Status, int> counts, _Status status) =>
      counts[status] = (counts[status] ?? 0) + 1;

  /// `Undefined parameter types:` and a line per name (the latest
  /// expression wins), as in cucumber-js.
  String? _formatUndefinedParameterTypes() {
    final byName = <String, messages.UndefinedParameterType>{
      for (final type in query.findAllUndefinedParameterTypes())
        type.name: type,
    };
    if (byName.isEmpty) return null;
    return 'Undefined parameter types:\n\n'
        '${byName.values.map((t) => '- "${t.name}" e.g. `${t.expression}`').join('\n')}';
  }

  /// A scenario attempt: its name and location, then its steps (with the
  /// messages of non-passing ones) and its non-passing hooks.
  String _formatAttempt(
    int index,
    messages.TestCaseStarted attempt, {
    bool retried = false,
  }) {
    final prefix = '$index) ';
    final pickle = query.findPickleBy(attempt);
    final number = attempt.attempt;
    final attemptText = number > 0 || retried
        ? ' (attempt ${number + 1}${retried ? ', retried' : ''})'
        : '';
    final location = pickle == null ? null : _pickleLocation(pickle);
    final header =
        'Scenario: ${pickle == null ? '' : _name(pickle)}$attemptText'
        '${location == null ? '' : ' # $location'}';

    final rows = <(_Status, String, String?, String?)>[];
    var beforePickleSteps = true;
    for (final (finished, testStep) in query.findTestStepFinishedAndTestStepBy(
      attempt,
    )) {
      final result = finished.testStepResult;
      if (_isPickleStep(testStep)) {
        beforePickleSteps = false;
        final pickleStep = query.findPickleStepBy(testStep);
        final step = pickleStep == null ? null : query.findStepBy(pickleStep);
        final keyword = step?.keyword ?? '${snippetKeyword(pickleStep?.type)} ';
        final snippets = result.status == _Status.undefined && !retried
            ? _snippetsOf(pickleStep)
            : const <String>[];
        _snippets.addAll(snippets);
        rows.add((
          result.status,
          '$keyword${pickleStep?.text ?? ''}',
          step == null || pickle == null
              ? null
              : '${pickle.uri}:${step.location.line}',
          _stepMessage(result, hasSnippet: snippets.isNotEmpty),
        ));
      } else if (result.status != _Status.passed) {
        final hook = query.findHookBy(testStep);
        final before = switch (hook?.type) {
          messages.HookType.beforeTestCase => true,
          messages.HookType.afterTestCase => false,
          _ => beforePickleSteps,
        };
        rows.add((
          result.status,
          '${before ? 'Before' : 'After'} hook${_quotedName(hook?.name)}',
          _sourceLocation(hook?.sourceReference),
          _stepMessage(result, hasSnippet: false),
        ));
      }
    }

    final indent = ' ' * prefix.length;
    final width = rows.fold(
      0,
      (width, row) => row.$1.value.length > width ? row.$1.value.length : width,
    );
    final lines = [
      '$prefix$header',
      if (rows.isEmpty && _worldErrors[attempt.id] != null)
        _indent(_worldErrors[attempt.id]!, indent),
    ];
    for (final (status, text, location, message) in rows) {
      lines.add(
        '$indent${status.value.padRight(width)} $text'
        '${location == null ? '' : ' # $location'}',
      );
      if (message != null) {
        lines.add(_indent(message, ' ' * (indent.length + width + 3)));
      }
    }
    for (final (finished, _) in query.findTestStepFinishedAndTestStepBy(
      attempt,
    )) {
      for (final attachment in query.findAttachmentsBy(finished)) {
        if (attachment.mediaType == 'text/x.cucumber.stacktrace+plain' &&
            attachment.body.startsWith('Additional failure in "')) {
          lines.add(_indent(attachment.body, indent));
        }
      }
    }
    return lines.join('\n');
  }

  /// A failed test run hook: its kind, name and location, and its message.
  String _formatTestRunHook(int index, messages.TestRunHookFinished hook) {
    final prefix = '$index) ';
    final definition = query.findHookBy(hook);
    final kind = switch (definition?.type) {
      messages.HookType.afterTestRun => 'AfterAll',
      messages.HookType.beforeTestRun => 'BeforeAll',
      _ => 'Test run',
    };
    final location = _sourceLocation(definition?.sourceReference);
    final result = hook.result;
    final message = _stepMessage(result, hasSnippet: false);
    return [
      '$prefix$kind hook${_quotedName(definition?.name)} '
          '(${result.status.value.toLowerCase()})'
          '${location == null ? '' : ' # $location'}',
      if (message != null) _indent(message, ' ' * (prefix.length + 2)),
    ].join('\n');
  }

  /// What a person needs to know about a non-passing [result].
  static String? _stepMessage(
    messages.TestStepResult result, {
    required bool hasSnippet,
  }) {
    final message = result.message?.trimRight();
    final text = message == null || message.isEmpty ? null : message;
    return switch (result.status) {
      _Status.failed || _Status.ambiguous =>
        text ?? result.exception?.message ?? result.exception?.type,
      _Status.pending => text == null ? 'Pending' : 'Pending: $text',
      _Status.undefined =>
        hasSnippet
            ? 'Undefined. Implement it with the snippet below.'
            : 'Undefined.',
      // A skip without a reason has the message `skipped`.
      _Status.skipped =>
        text == null || text.toLowerCase() == 'skipped'
            ? null
            : 'Skipped: $text',
      _Status.passed || _Status.unknown => null,
    };
  }

  /// The snippets suggested for [pickleStep], one per suggestion.
  List<String> _snippetsOf(messages.PickleStep? pickleStep) => [
    if (pickleStep != null)
      for (final suggestion in query.findSuggestionsBy(pickleStep))
        if (suggestion.snippets.isNotEmpty)
          formatSnippets([
            for (final snippet in suggestion.snippets) snippet.code,
          ]),
  ];

  /// `uri:line` of [pickle].
  String _pickleLocation(messages.Pickle pickle) {
    final line = query.findLocationOf(pickle)?.line;
    return line == null ? pickle.uri : '${pickle.uri}:$line';
  }

  String _name(messages.Pickle pickle) {
    final lineage = query.findLineageBy(pickle);
    return lineage == null ? pickle.name : _naming.reduce(lineage, pickle);
  }

  /// `5 scenarios (1 failed, 1 undefined, 3 passed)`, as in cucumber-js.
  static String _formatCounts(String noun, Map<_Status, int> counts) {
    final total = counts.values.fold(0, (a, b) => a + b);
    final text = '$total $noun${total == 1 ? '' : 's'}';
    if (total == 0) return text;
    final details = [
      for (final status in _reportOrder)
        if ((counts[status] ?? 0) > 0)
          '${counts[status]} ${status.value.toLowerCase()}',
    ];
    return '$text (${details.join(', ')})';
  }

  /// `0m01.234s (executing steps: 0m00.567s)`, as in cucumber-js, or `null`
  /// while the run has not finished.
  String? _formatDuration() {
    final run = query.findTestRunDuration();
    if (run == null) return null;
    var steps = Duration.zero;
    for (final finished in query.findAllTestStepFinished()) {
      steps += _toDuration(finished.testStepResult.duration);
    }
    return '${formatDuration(_toDuration(run))} '
        '(executing steps: ${formatDuration(steps)})';
  }

  static Duration _toDuration(messages.Duration duration) => Duration(
    microseconds:
        duration.seconds * Duration.microsecondsPerSecond +
        duration.nanos ~/ 1000,
  );
}

/// [duration] in cucumber-js's summary format: `<minutes>m<ss>.<mmm>s`, such
/// as `0m01.234s`. Unlike cucumber-js, minutes are not wrapped at an hour.
String formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  final millis = (duration.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '${minutes}m$seconds.${millis}s';
}

String _quotedName(String? name) =>
    name == null || name.isEmpty ? '' : ' "$name"';

String? _sourceLocation(messages.SourceReference? reference) {
  final uri = reference?.uri;
  if (uri == null || uri.isEmpty) return null;
  final line = reference?.location?.line;
  return line == null ? uri : '$uri:$line';
}

String _indent(String text, String prefix) =>
    text.split('\n').map((line) => '$prefix$line'.trimRight()).join('\n');
