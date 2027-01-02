import 'dart:async';

import 'package:cucumber_messages/cucumber_messages.dart' as messages;

/// Receives the Cucumber Messages of a test run.
///
/// Supply a fresh instance once per plan. Registering the same instance
/// twice throws [ArgumentError]. Allocate resources on the first message:
/// native filtering can prevent the enclosing scope from running at all.
///
/// A delivery failure stops further messages to this plugin. Other plugins
/// continue receiving messages. The final run result records plugin errors.
/// Failures writing the terminal envelope or closing observers cannot be
/// reflected in an already emitted `testRunFinished` or a replay of it.
abstract interface class Plugin {
  /// Called for each message, in emission order. Changes to nested lists are
  /// local to this observer. Return a future to defer
  /// subsequent messages until this write completes. The bus fails a slow
  /// observer if more than 4096 messages accumulate behind a pending write.
  FutureOr<void> onMessage(messages.Envelope envelope);

  /// Called once when the plan finishes, after pending writes finish, even
  /// after delivery failure or when no messages were sent. Return a future
  /// for asynchronous cleanup. Observers are closed in registration order.
  FutureOr<void> close();
}

/// A [Plugin] that keeps every message in memory.
///
/// Useful in tests and for hosts that post-process a run.
final class CollectingPlugin implements Plugin {
  final List<messages.Envelope> _envelopes = [];

  /// Whether [close] has been called.
  bool get isClosed => _closed;
  bool _closed = false;

  /// The messages received so far, in order.
  List<messages.Envelope> get envelopes => List.unmodifiable(_envelopes);

  @override
  void onMessage(messages.Envelope envelope) => _envelopes.add(envelope);

  @override
  void close() => _closed = true;
}

/// A [Plugin] that forwards each message to a callback.
final class CallbackPlugin implements Plugin {
  /// Creates a plugin that calls [onEnvelope] for each message, and [onClose]
  /// when the run ends.
  CallbackPlugin(this.onEnvelope, {this.onClose});

  /// Called for each message.
  final FutureOr<void> Function(messages.Envelope envelope) onEnvelope;

  /// Called when the run ends.
  final FutureOr<void> Function()? onClose;

  @override
  FutureOr<void> onMessage(messages.Envelope envelope) => onEnvelope(envelope);

  @override
  FutureOr<void> close() => onClose?.call();
}
