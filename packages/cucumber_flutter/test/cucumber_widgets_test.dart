// Declares widget-test suites in this file and checks what their steps and
// hooks saw. Failing scenarios are run by end_to_end_test.dart instead.
import 'dart:async';

import 'package:cucumber_flutter/cucumber_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class TapWorld extends FlutterWorld {
  final testers = <WidgetTester>[];
}

/// A World with a superclass of its own, mixing in FlutterWorld.
class Base {}

class MixedWorld extends Base with FlutterWorld {}

class Counter extends StatefulWidget {
  const Counter({super.key});

  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: GestureDetector(
      key: const Key('counter-button'),
      onTap: () => setState(() => _taps++),
      child: Text('$_taps'),
    ),
  );
}

List<Glue> glue<W extends FlutterWorld>(List<String> seen) => [
  BeforeAll(() {
    try {
      DefaultFlutterWorld().tester;
    } on StateError catch (e) {
      seen.add('BeforeAll: ${e.message}');
    }
  }),
  Before((W w) => seen.add('Before: ${w.tester.runtimeType}')),
  Given('a button that counts taps', (W w) async {
    await w.tester.pumpWidget(const Counter());
    w.log('pumped');
  }),
  When('I tap it {int} times', (W w, int times) async {
    for (var i = 0; i < times; i++) {
      await w.tester.tap(find.byKey(const Key('counter-button')));
      await w.tester.pump();
    }
  }),
  Then('it shows {string}', (W w, String text) {
    expect(find.text(text), findsOneWidget);
  }),
  Then('there is no button', (W w) {
    expect(find.byKey(const Key('counter-button')), findsNothing);
    seen.add('scenario: ${w.scenario.name}');
  }),
  After((W w) => seen.add('After: ${w.tester.runtimeType}')),
];

void main() {
  test('widget suites reject async Worlds before declaring tests', () {
    expect(
      () => cucumberWidgets(
        features: ['test/features/widgets.feature'],
        world: () async => TapWorld(),
        glue: [],
      ),
      throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'world')),
    );
  });
  test('widget suites infer the World from merged options', () {
    final base = CucumberOptions(world: MixedWorld.new, glue: []);
    final suite = CucumberWidgetSuite(base.merge(CucumberOptions(retry: 0)));
    final MixedWorld world = suite.options.world!();
    expect(world, isA<FlutterWorld>());
  });
  final originalReporter = reportTestException;
  tearDownAll(() => expect(reportTestException, same(originalReporter)));
  group('retrying a mounted counter', () {
    late WidgetTester Function() firstTester;
    final attempts = <TapWorld>[];
    final events = <String>[];
    tearDownAll(() {
      expect(events, ['before 0', 'after 0', 'reset', 'before 1', 'after 1']);
      expect(attempts.last, isNot(same(attempts.first)));
      expect(attempts.last.testers.single, same(attempts.first.testers.single));
    });
    cucumberWidgets(
      suiteName: 'retry',
      features: ['test/features/widgets.feature'],
      names: ['^tapping a button\$'],
      world: TapWorld.new,
      retry: 1,
      resetForRetry: (tester) async {
        expect(firstTester, throwsStateError);
        expect(find.byType(Counter), findsNothing);
        expect(tester, same(attempts.first.testers.single));
        events.add('reset');
      },
      glue: [
        ...glue<TapWorld>([]),
        Before((TapWorld world) {
          if (world.scenario.attempt == 0) {
            firstTester = Zone.current.bindCallback(() => world.tester);
            expect(firstTester(), same(world.tester));
          }
          attempts.add(world);
          world.testers.add(world.tester);
          events.add('before ${world.scenario.attempt}');
        }),
        After.scenario((scenario) {
          expect(find.text('2'), findsOneWidget);
          events.add('after ${scenario.attempt}');
          if (scenario.attempt == 0) throw StateError('retry after mounting');
        }),
        AfterAll(() => expect(firstTester, throwsStateError)),
      ],
    );
  });

  test('retry requires an explicit application reset', () {
    expect(
      () => cucumberWidgets(
        features: ['test/features/widgets.feature'],
        glue: glue<FlutterWorld>([]),
        retry: 1,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains('resetForRetry'),
        ),
      ),
    );
  });

  final typed = <String>[];
  final worlds = <String, TapWorld>{};
  final messages = CollectingPlugin();
  group('with a FlutterWorld', () {
    WidgetTester Function()? previousTester;
    var executed = 0;
    setUp(() => executed++);
    tearDownAll(() {
      expect(
        typed.first,
        'BeforeAll: FlutterWorld.tester can only be used while a scenario of a '
        'cucumberWidgets suite is running.',
      );
      final order = worlds.keys.toList();
      expect(order, hasLength(executed));
      expect(
        order,
        everyElement(isIn(['tapping a button', 'a new widget tree'])),
      );
      expect(typed.skip(1), [
        for (final name in order) ...[
          'Before: WidgetTester',
          if (name == 'a new widget tree') 'scenario: a new widget tree',
          'After: WidgetTester',
        ],
      ]);
      for (final MapEntry(key: name, value: world) in worlds.entries) {
        expect(world.testers, hasLength(name == 'tapping a button' ? 3 : 1));
        expect(world.testers.toSet(), hasLength(1), reason: 'one tester');
      }
      _checkReport(messages, order);
    });
    cucumberWidgets(
      features: ['test/features/widgets.feature'],
      world: TapWorld.new,
      glue: [
        ...glue<TapWorld>(typed),
        Before((TapWorld w) {
          if (previousTester case final read?) expect(read, throwsStateError);
          previousTester = Zone.current.bindCallback(() => w.tester);
          worlds[w.scenario.name] = w;
        }),
        BeforeStep((TapWorld w) => w.testers.add(w.tester)),
        After((TapWorld w) {
          if (w.scenario.name == 'tapping a button') {
            w.attach(
              w.parameters['label']! as String,
              mediaType: 'text/plain',
              fileName: 'counter.txt',
            );
            w.link('https://example.org/counter', title: 'Counter');
          }
        }),
      ],
      worldParameters: {'label': 'taps'},
      observers: [messages],
      suiteName: 'typed',
    );
  });

  void checkHooks(List<String> events) {
    var executed = 0;
    setUp(() => executed++);
    tearDownAll(() {
      expect(events.where((s) => s.startsWith('Before:')), hasLength(executed));
      expect(events.where((s) => s.startsWith('After:')), hasLength(executed));
      if (executed == 2) {
        expect(events, contains('scenario: a new widget tree'));
      }
    });
  }

  final defaulted = <String>[];
  group('without a world', () {
    checkHooks(defaulted);
    cucumberWidgets(
      features: ['test/features/widgets.feature'],
      glue: glue<FlutterWorld>(defaulted),
      suiteName: 'default',
    );
  });

  final mixed = <String>[];
  group('with FlutterWorld mixed in', () {
    checkHooks(mixed);
    cucumberWidgets(
      features: ['test/features/widgets.feature'],
      world: MixedWorld.new,
      glue: glue<MixedWorld>(mixed),
      suiteName: 'mixed',
    );
  });
}

void _checkReport(CollectingPlugin messages, List<String> scenarios) {
  expect(
    messages.envelopes.map((e) => e.pickle?.name).nonNulls,
    unorderedEquals(['tapping a button', 'a new widget tree']),
  );
  final statuses = [
    for (final e in messages.envelopes)
      if (e.testStepFinished case final finished?)
        finished.testStepResult.status.value,
  ];
  expect(statuses, everyElement('PASSED'));
  // Four hooks per selected scenario, plus its steps.
  expect(
    statuses,
    hasLength(
      scenarios.fold<int>(0, (n, s) => n + (s == 'tapping a button' ? 7 : 5)),
    ),
  );
  expect(
    [
      for (final e in messages.envelopes)
        if (e.attachment case final attachment?) attachment.body,
    ],
    [
      if (scenarios.contains('tapping a button')) ...[
        'pumped',
        'taps',
        'https://example.org/counter',
      ],
    ],
  );
  expect(messages.envelopes.last.testRunFinished?.success, isTrue);
}
