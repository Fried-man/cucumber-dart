import 'package:cucumber/cucumber.dart';
import 'package:cucumber/src/options.dart' show andTags;
import 'package:test/test.dart';

class _World {}

// #docregion smoke
CucumberOptions<W> smoke<W extends Object>(CucumberOptions<W> base) =>
    base.merge(CucumberOptions(tags: '@smoke'));
// #enddocregion smoke

void main() {
  group('CucumberOptions', () {
    test('a shared filter preserves each caller’s static World type', () {
      final shop = smoke(CucumberOptions(world: _World.new, tags: '@shop'));
      final other = smoke(CucumberOptions(world: () => 42));
      final _World world = shop.world!();
      final int value = other.world!();
      expect(world, isA<_World>());
      expect(value, 42);
      expect(shop.tags, '(@shop) and (@smoke)');
      expect(other.tags, '@smoke');
    });

    test('shared overlays retain each concrete World through widening', () {
      final suites = <CucumberOptions<Object>>[
        CucumberOptions<_World>(world: _World.new),
        CucumberOptions<String>(world: () => 'other'),
      ];
      final shared = CucumberOptions(tags: '@smoke');
      final merged = [for (final suite in suites) suite.merge(shared)];
      expect(merged.first, isA<CucumberOptions<_World>>());
      expect(merged.last, isA<CucumberOptions<String>>());
      expect(merged.map((o) => o.tags), everyElement('@smoke'));
      expect(merged.first.world!(), isA<_World>());
      expect(merged.last.world!(), 'other');
      expect(
        () => suites.first.merge(CucumberOptions(world: Object.new)),
        throwsArgumentError,
      );
      final replacement = _World();
      expect(
        suites.first.merge(CucumberOptions(world: () => replacement)).world!(),
        same(replacement),
      );
    });

    test('Dart suites reject async Worlds before declaring tests', () {
      expect(
        () => cucumber(
          features: ['fixtures/guide/features/cart.feature'],
          world: () async => _World(),
          glue: [],
        ),
        throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'world')),
      );
    });
    test(
      'configuration-first options introduce a typed World with withWorld',
      () {
        final base = CucumberOptions(tags: '@shop');
        final typed = base.withWorld(_World.new);
        final explicit = CucumberOptions<_World>(
          tags: '@shop',
        ).merge(CucumberOptions(world: _World.new));
        final _World first = typed.world!();
        final _World second = explicit.world!();
        expect(first, isNot(same(second)));
        expect(typed.tags, explicit.tags);
        expect(base.merge(typed), isNot(isA<CucumberOptions<_World>>()));
      },
    );

    test('infers the World through overrides and suite construction', () {
      final base = CucumberOptions(world: _World.new, glue: []);
      final merged = base.merge(CucumberOptions(tags: '@shop'));
      final suite = CucumberSuite(merged);
      final _World world = suite.options.world!();
      expect(world, isA<_World>());
      expect(suite.options.tags, '@shop');
    });

    test('freezes parameter trees and redacts diagnostics', () {
      final nested = <String>['secret'];
      final options = CucumberOptions(worldParameters: {'nested': nested});
      nested.clear();
      final copy = options.worldParameters!['nested']! as List<Object?>;
      expect(copy, ['secret']);
      expect(copy.clear, throwsUnsupportedError);
      expect('$options', isNot(contains('secret')));
    });

    test('rejects non-JSON values and cycles with a path', () {
      final cycle = <Object?>[];
      cycle.add(cycle);
      for (final value in [
        cycle,
        {1: 'x'},
        <int>{1},
        double.nan,
      ]) {
        expect(
          () => CucumberOptions(worldParameters: {'bad': value}),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '$e',
              'path',
              contains('worldParameters.bad'),
            ),
          ),
        );
      }
    });

    test('copies lists and maps into unmodifiable ones', () {
      final features = ['features/'];
      final parameters = <String, Object?>{'a': 1};
      final options = CucumberOptions(
        features: features,
        worldParameters: parameters,
      );
      features.add('more/');
      parameters['b'] = 2;
      expect(options.features, ['features/']);
      expect(options.worldParameters, {'a': 1});
      expect(() => options.features!.add('x'), throwsUnsupportedError);
      expect(() => options.worldParameters!['x'] = 1, throwsUnsupportedError);
    });

    test('observer ownership is independent of configured reports', () {
      final plugin = CollectingPlugin();
      final list = <Plugin>[plugin];
      final base = CucumberOptions(observers: list);
      list.clear();
      final other = base.merge(CucumberOptions(plugins: ['summary']));
      expect(other.observers, [plugin]);
      expect(other.observers!.clear, throwsUnsupportedError);
      expect('$other', contains('observers: 1'));
      expect(other.merge(CucumberOptions(observers: [])).observers, isEmpty);
    });

    test('merge: values set in the other options win', () {
      final glue = <Glue>[Given('a step', () {})];
      final base = CucumberOptions(
        glue: glue,
        world: _World.new,
        features: ['features/'],
        names: ['a'],
        retry: 1,
        order: 'reverse',
        dryRun: false,
        failOnEmpty: false,
        plugins: ['message:a.ndjson'],
        suiteName: 'base',
        profile: 'ci',
        mapTags: true,
        scenarioTimeout: const Timeout(Duration(seconds: 5)),
      );
      final merged = base.merge(
        CucumberOptions(
          features: ['other/'],
          retry: 2,
          dryRun: true,
          failOnEmpty: true,
          plugins: ['message:b.ndjson'],
          mapTags: false,
        ),
      );
      expect(merged.glue, glue);
      expect(merged.world, same(base.world));
      expect(merged.features, ['other/'], reason: 'lists are replaced');
      expect(merged.names, ['a']);
      expect(merged.retry, 2);
      expect(merged.order, 'reverse');
      expect(merged.dryRun, isTrue);
      expect(merged.failOnEmpty, isTrue);
      expect(merged.plugins, ['message:b.ndjson']);
      expect(merged.suiteName, 'base');
      expect(merged.profile, 'ci');
      expect(merged.mapTags, isFalse);
      final diagnostic = '$merged';
      for (final field in [
        'glue: 1 values',
        'world: ',
        'features: [other/]',
        'names: [a]',
        'order: reverse',
        'dryRun: true',
        'failOnEmpty: true',
        'plugins: [message:b.ndjson]',
        'suiteName: base',
        'profile: ci',
        'mapTags: false',
        'scenarioTimeout: ${base.scenarioTimeout}',
      ]) {
        expect(diagnostic, contains(field));
      }
      expect(diagnostic, isNot(contains('a step')));
      expect(merged.scenarioTimeout, const Timeout(Duration(seconds: 5)));
    });

    test(
      'merge: an explicit suite can replace factories and clear filters',
      () {
        final base = CucumberOptions(
          glue: [Given('old', () {})],
          world: _World.new,
          names: ['checkout'],
          order: 'reverse',
          suiteName: 'local',
          profile: 'smoke',
          scenarioTimeout: const Timeout.factor(2),
        );
        final world = _World();
        final merged = base.merge(
          CucumberOptions(
            glue: [],
            world: () => world,
            names: [],
            order: 'defined',
            suiteName: 'shard',
            profile: 'ci',
            scenarioTimeout: Timeout.none,
          ),
        );
        expect(merged.glue, isEmpty);
        expect(merged.world!(), same(world));
        expect(merged.names, isEmpty);
        expect(merged.order, 'defined');
        expect(merged.suiteName, 'shard');
        expect(merged.profile, 'ci');
        expect(merged.scenarioTimeout, Timeout.none);
      },
    );

    test('merge: unset values do not override', () {
      final base = CucumberOptions(retry: 3, features: ['x/'], tags: '@a');
      final merged = base.merge(CucumberOptions());
      expect(merged.retry, 3);
      expect(merged.features, ['x/']);
      expect(merged.tags, '@a');
    });

    test('merge: tags are combined with and', () {
      final merged = CucumberOptions(
        tags: '@a or @b',
      ).merge(CucumberOptions(tags: 'not @wip'));
      expect(merged.tags, '(@a or @b) and (not @wip)');
    });

    test('merge: world parameters are merged recursively', () {
      final merged =
          CucumberOptions(
            worldParameters: {
              'url': 'http://a',
              'db': {'host': 'a', 'port': 1},
              'list': [1, 2],
            },
          ).merge(
            CucumberOptions(
              worldParameters: {
                'db': {'port': 2},
                'list': [3],
                'extra': true,
              },
            ),
          );
      expect(merged.worldParameters, {
        'url': 'http://a',
        'db': {'host': 'a', 'port': 2},
        'list': [3],
        'extra': true,
      });
    });

    test('toString lists the fields that are set', () {
      expect(
        CucumberOptions(retry: 1, tags: '@a').toString(),
        'CucumberOptions(tags: @a, retry: 1)',
      );
    });
  });

  group('andTags', () {
    test('ignores missing and blank expressions', () {
      expect(andTags(null, null), isNull);
      expect(andTags('  ', null), isNull);
      expect(andTags('@a', null), '@a');
      expect(andTags(null, '@b'), '@b');
      expect(andTags('', '@b'), '@b');
      expect(andTags('@a', '@b'), '(@a) and (@b)');
    });
  });
}
