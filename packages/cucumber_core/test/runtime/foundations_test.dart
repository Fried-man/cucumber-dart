import 'dart:io';

import 'package:cucumber_core/engine.dart';
import 'package:cucumber_core/src/runtime/errors.dart';
import 'package:cucumber_core/src/runtime/ids.dart' show fnv64, messageIdRandom;
import 'package:cucumber_core/src/runtime/message_bus.dart';
import 'package:cucumber_core/src/source_reference.dart'
    show displayUri, sourceFromTrace;
import 'package:cucumber_messages/cucumber_messages.dart' as messages;
import 'package:stack_trace/stack_trace.dart';
import 'package:test/test.dart';

class _TextOnlyTrace extends Trace {
  _TextOnlyTrace() : super([]);
  @override
  List<Frame> get frames => throw const FormatException('invalid frame');

  @override
  String toString() => 'native callback\n';
}

void main() {
  test('World snapshots copy shared subtrees but reject ancestor cycles', () {
    final shared = <Object?>['reader'];
    final copy = copyWorldParameters({'a': shared, 'b': shared});
    (copy['a']! as List<Object?>).clear();
    expect(copy['b'], ['reader']);
    shared.add(shared);
    expect(
      () => copyWorldParameters({'roles': shared}),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'path',
          contains('Cycle at worldParameters.roles[1]'),
        ),
      ),
    );
  });

  test('keeps the original diagnostic when trace decoding fails', () {
    expect(
      filterStackTrace(_TextOnlyTrace(), gherkinFrame: 'a.feature:3'),
      'native callback\na.feature:3',
    );
  });

  test('a sandbox without a working directory retains file URIs', () {
    final file = Uri.base.resolve('test/steps.dart');
    final displayed = IOOverrides.runZoned(
      () => displayUri(file),
      getCurrentDirectory: () => throw UnsupportedError('sandbox'),
    );
    expect(displayed, file.toString());
  });

  test('source capture survives a working directory removed by the host', () {
    expect(SourceReference.capture()?.uri, endsWith('foundations_test.dart'));
    final reference = IOOverrides.runZoned(
      () => SourceReference.capture(),
      getCurrentDirectory: () =>
          throw const FileSystemException('Working directory removed'),
    );
    expect(reference, isNull);
  });

  test('browser traces identify user frames and tolerate SDK-only stacks', () {
    expect(
      sourceFromTrace('    at open (https://example.org/app.dart:13:5)'),
      const SourceReference('https://example.org/app.dart', 13, 5),
    );
    expect(sourceFromTrace('dart:async 1:2  scheduleMicrotask'), isNull);
    expect(
      sourceFromTrace(
        '#0      native (native)\n#1      open (package:shop/app.dart:7:3)',
      ),
      const SourceReference('package:shop/app.dart', 7, 3),
    );
  });
  test(
    'the default platform exposes no host environment or CI credentials',
    () {
      const platform = CucumberPlatform();
      expect(platform.environment, isEmpty);
      expect(platform.meta().ci, isNull);
    },
  );

  test('references preserve package URIs and distinguish source columns', () {
    final uri = displayUri(Uri.parse('package:app/steps.dart'));
    expect(uri, 'package:app/steps.dart');
    final locations = {SourceReference(uri, 4, 1), SourceReference(uri, 4, 2)};
    expect(locations, hasLength(2));
    expect(
      locations,
      contains(const SourceReference('package:app/steps.dart', 4, 1)),
    );
  });

  test('invalid World data identifies its nested path', () {
    for (final value in <Object>[
      {1: 'bad'},
      double.infinity,
      DateTime.utc(2025),
    ]) {
      expect(
        () => copyWorldParameters({
          'users': [value],
        }),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'path',
            contains('worldParameters.users[0]'),
          ),
        ),
      );
    }
  });

  group('ids', () {
    test('only unsupported entropy falls back to ordinary UUID generation', () {
      final random = messageIdRandom(
        () => throw UnsupportedError('no entropy'),
      );
      final ids = IdScheme.deterministic(random: random);
      expect(
        ids.newId(),
        matches(
          r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
        ),
      );
      expect(
        () => messageIdRandom(() => throw StateError('broken provider')),
        throwsStateError,
      );
    });
    test('fnv64 matches the FNV-1a 64-bit reference vectors', () {
      expect(fnv64(''), 'cbf29ce484222325');
      expect(fnv64('a'), 'af63dc4c8601ec8c');
      expect(fnv64('foobar'), '85944171f73967e8');
    });

    test('incrementing scheme shares one counter', () {
      final ids = IdScheme.incrementing();
      expect(ids.forSource('a.feature')(), '0');
      expect(ids.forGlue(0, 'x'), '1');
      expect(ids.newId(), '2');
    });

    test('deterministic scheme gives stable static IDs', () {
      final a = IdScheme.deterministic();
      final b = IdScheme.deterministic();
      final ga = a.forSource('features/x.feature');
      final gb = b.forSource('features/x.feature');
      expect([ga(), ga()], [gb(), gb()]);
      expect(ga(), '${fnv64('features/x.feature')}-2');
      expect(
        a.forSource('features/x.feature')(),
        '${fnv64('features/x.feature')}-0',
      );
      expect(a.forGlue(3, 'k'), b.forGlue(3, 'k'));
      expect(a.forGlue(3, 'k'), isNot(a.forGlue(4, 'k')));
      expect(a.newId(), isNot(b.newId()));
    });

    test('UUIDs are version 4', () {
      final id = IdScheme.deterministic().newId();
      expect(
        id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      );
    });
  });

  group('MessageBus', () {
    messages.Envelope source(String uri) => messages.Envelope(
      source: messages.Source(
        uri: uri,
        data: '',
        mediaType: messages.SourceMediaType.textXCucumberGherkinPlain,
      ),
    );

    test(
      'registration replays buffered messages only and ends on close',
      () async {
        final bus = MessageBus()..emit(source('before'));
        final early = CollectingPlugin();
        final late = CollectingPlugin();
        var closes = 0;
        bus.addPlugin(CallbackPlugin((_) {}, onClose: () => closes++));
        bus.addPlugin(early);
        expect(bus.isStarted, isFalse);
        await bus.start();
        expect(bus.isStarted, isTrue);
        await bus.start();
        bus
          ..addPlugin(late)
          ..emit(source('after'));
        await bus.close();
        await bus.close();
        expect(closes, 1);
        expect(early.envelopes.map((e) => e.source!.uri), ['before', 'after']);
        expect(late.envelopes.single.source!.uri, 'after');
        expect(() => bus.addPlugin(CollectingPlugin()), throwsStateError);
      },
    );

    test(
      'a blocked observer exceeding its backlog cannot stall other observers',
      () async {
        final fast = CollectingPlugin();
        var writes = 0;
        final bus = MessageBus([
          CallbackPlugin((_) async {
            writes++;
          }),
          fast,
        ]);
        await bus.start();
        final event = source('large.feature');
        for (var i = 0; i < 4097; i++) {
          bus.emit(event);
        }
        expect(bus.errors, isEmpty);
        bus
          ..emit(event)
          ..emit(event);
        await bus.close();
        expect(
          bus.errors.single.error.toString(),
          contains('backlog exceeded'),
        );
        expect(writes, 4097);
        expect(fast.envelopes, hasLength(4099));
      },
    );

    test('buffers until started', () async {
      final plugin = CollectingPlugin();
      final bus = MessageBus([plugin])..emit(source('a'));
      expect(plugin.envelopes, isEmpty);
      await bus.start();
      bus.emit(source('b'));
      expect(plugin.envelopes.map((e) => e.source!.uri), ['a', 'b']);
    });

    test(
      'replays large buffers in order without overrunning async plugins',
      () async {
        final seen = <String>[];
        final bus = MessageBus([
          CallbackPlugin((event) async {
            await Future<void>.value();
            seen.add(event.source!.uri);
          }),
        ]);
        final expected = List.generate(8200, (i) => '$i');
        for (final uri in expected) {
          bus.emit(source(uri));
        }
        await bus.start();
        expect(bus.errors, isEmpty);
        expect(seen, expected);
        await bus.close();
      },
    );

    test('discards the buffer when closed without starting', () async {
      final plugin = CollectingPlugin();
      final bus = MessageBus([plugin])..emit(source('a'));
      await bus.close();
      expect(plugin.envelopes, isEmpty);
      expect(plugin.isClosed, isTrue);
      expect(() => bus.emit(source('b')), throwsStateError);
    });
  });

  group('Status', () {
    test('is ordered by severity', () {
      expect(Status.failed.isWorseThan(Status.ambiguous), isTrue);
      expect(Status.skipped.worst(Status.pending), Status.pending);
      expect(Status.values.where((status) => status.isFailure), [
        Status.pending,
        Status.undefined,
        Status.ambiguous,
        Status.failed,
      ]);
      for (final status in Status.values) {
        expect(Status.fromMessage(status.toMessage()), status);
      }
    });
  });

  group('PickleOrder', () {
    test('parses specifications', () {
      expect(PickleOrder.parse('defined'), PickleOrder.defined);
      expect(PickleOrder.parse('reverse'), PickleOrder.reverse);
      expect((PickleOrder.parse('random:42') as RandomOrder).seed, 42);
      expect(PickleOrder.parse('random'), isA<RandomOrder>());
      expect(() => PickleOrder.parse('sideways'), throwsArgumentError);
    });

    test('random order is reproducible with its seed', () {
      final items = List.generate(20, (i) => i);
      final order = RandomOrder();
      expect(order.apply(items), RandomOrder(order.seed).apply(items));
      expect(order.apply(items), unorderedEquals(items));
    });
  });

  group('SourceReference', () {
    test('glue records where it was constructed', () {
      final glue = Given('x', () {});
      expect(glue.source, isNotNull);
      expect(glue.source!.uri, endsWith('foundations_test.dart'));
      expect(glue.source!.line, greaterThan(0));
    });

    test('records the line of the closest user frame', () {
      final line = Trace.current().frames.first.line!;
      final direct = Given('x', () {});
      Glue helper() => When('y', () {});
      final viaHelper = helper();
      expect(direct.source!.uri, 'test/runtime/foundations_test.dart');
      expect(direct.source!.line, line + 1);
      expect(direct.source!.column, isNotNull);
      expect(viaHelper.source!.line, line + 2);
    });
  });
}
