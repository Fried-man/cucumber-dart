import 'dart:async';
import 'dart:collection';

import 'package:cucumber_messages/cucumber_messages.dart' as messages;

import 'plugin.dart';

/// Delivers messages to plugins in order.
///
/// Messages emitted before [start] are buffered. Hosts declare suites
/// synchronously but only start a run when at least one test runs, so a suite
/// whose tests are all filtered out writes nothing (design §6).
final class MessageBus {
  static const _maxBacklog = 4096;

  /// Creates a bus delivering to [plugins].
  MessageBus([List<Plugin> plugins = const []]) {
    plugins.forEach(addPlugin);
  }

  final _plugins = LinkedHashSet<Plugin>.identity();
  final Set<Plugin> _disabled = Set.identity();
  final _queues = Map<Plugin, Queue<messages.Envelope>>.identity();
  final _writes = Map<Plugin, Future<void>>.identity();
  final List<AsyncError> _errors = [];

  /// Observer errors in delivery order, including failures during shutdown.
  List<AsyncError> get errors => List.unmodifiable(_errors);
  final List<messages.Envelope> _buffer = [];
  final Queue<messages.Envelope> _pending = Queue();
  bool _started = false;
  bool _closed = false;

  /// Whether [start] has been called.
  bool get isStarted => _started;

  /// Whether [close] has been called.
  bool get isClosed => _closed;

  /// Adds a plugin. Messages already delivered are not replayed, but buffered
  /// ones will be.
  void addPlugin(Plugin plugin) {
    if (_closed) throw StateError('The message bus is closed.');
    if (!_plugins.add(plugin)) {
      throw ArgumentError('A plugin instance can only be registered once.');
    }
  }

  /// Emits [envelope]: delivers it now if the bus has started, otherwise
  /// buffers it.
  void emit(messages.Envelope envelope) {
    if (_closed) throw StateError('The message bus is closed.');
    if (_started) {
      _deliver(envelope);
    } else {
      // A host can access the document through the plan before start().
      _buffer.add(
        envelope.gherkinDocument == null ? envelope : _copy(envelope),
      );
    }
  }

  /// Starts delivery, flushing buffered messages first. Calling it again does
  /// nothing.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    // A synchronous replay can fill even an immediately completing async
    // writer's queue before its first microtask gets a chance to run.
    var batchSize = 0;
    for (final envelope in _buffer) {
      _deliver(envelope);
      if (++batchSize == _maxBacklog) {
        await flush();
        batchSize = 0;
      }
    }
    _buffer.clear();
    if (_writes.isNotEmpty) await flush();
  }

  /// Closes every plugin. Buffered messages are discarded if the bus was never
  /// started.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _buffer.clear();
    await flush();
    for (final plugin in _plugins) {
      try {
        await plugin.close();
      } on Object catch (error, stack) {
        _errors.add(AsyncError(error, stack));
      }
    }
  }

  /// Waits for all outstanding asynchronous observers.
  Future<void> flush() async {
    while (_writes.isNotEmpty) {
      await Future.wait(_writes.values.toList());
    }
  }

  Future<void> _drain(Plugin plugin, Future<void> first) async {
    try {
      await first;
      final queue = _queues[plugin]!;
      while (queue.isNotEmpty) {
        await plugin.onMessage(queue.removeFirst());
      }
    } on Object catch (error, stack) {
      _disabled.add(plugin);
      _errors.add(AsyncError(error, stack));
    } finally {
      _queues.remove(plugin);
      unawaited(_writes.remove(plugin));
    }
  }

  void _deliver(messages.Envelope envelope) {
    // A synchronous observer can abort a case. Finish distributing the
    // triggering event before delivering the resulting terminal events.
    _pending.add(envelope);
    if (_pending.length > 1) return;
    while (_pending.isNotEmpty) {
      _broadcast(_pending.first);
      _pending.removeFirst();
    }
  }

  void _broadcast(messages.Envelope envelope) {
    for (final plugin in _plugins) {
      if (_disabled.contains(plugin)) continue;
      try {
        final queue = _queues[plugin];
        if (queue != null) {
          if (queue.length >= _maxBacklog) {
            throw StateError('Plugin backlog exceeded $_maxBacklog messages.');
          }
          queue.add(_copy(envelope));
          continue;
        }
        final write = plugin.onMessage(_copy(envelope));
        if (write is Future<void>) {
          _queues[plugin] = Queue();
          _writes[plugin] = _drain(plugin, write);
        }
      } on Object catch (error, stack) {
        _disabled.add(plugin);
        _errors.add(AsyncError(error, stack));
      }
    }
  }

  // The protocol's generated codecs rebuild nested collections (including
  // lists of IDs) without encoding text. Keep each observer's edits local.
  static messages.Envelope _copy(messages.Envelope envelope) =>
      messages.Envelope.fromJson(envelope.toJson());
}
