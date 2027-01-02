import 'package:cucumber_core/engine.dart';
import 'package:cucumber_core/src/glue/definitions.dart';
import 'package:cucumber_core/src/glue/function_shapes.g.dart';
import 'package:cucumber_core/src/glue/support_code_library.dart';
import 'package:test/test.dart';

class ShopWorld extends World {
  final List<String> events = [];
}

class OtherWorld {}

class _UnsupportedPattern implements Pattern {
  @override
  Iterable<Match> allMatches(String string, [int start = 0]) => const [];

  @override
  Match? matchAsPrefix(String string, [int start = 0]) => null;
}

class Color {
  Color(this.name);
  final String name;
}

SupportCodeLibrary load<W extends Object>(List<Glue> glue) =>
    SupportCodeLibrary.load<W>(glue, ids: IdScheme.incrementing());

Matcher throwsGlueError(Object message) => throwsA(
  isA<GlueException>().having(
    (e) => e.errors.map((e) => e.message).join('\n'),
    'messages',
    message,
  ),
);

void main() {
  test('scoped flags do not add a transformer argument on supporting VMs', () {
    const pattern = '(?i:red|blue)';
    final type = ParameterType<Color>.single('color', pattern, Color.new);
    try {
      RegExp(type.regexp as String);
    } on FormatException {
      expect(
        () => load([type]),
        throwsGlueError(contains('invalid regexp /$pattern/')),
      );
      return;
    }
    final library = load([type, Given('paint {color}', (Color color) {})]);
    expect(
      library.stepDefinitions.single.match('paint BLUE')!.single.group.value,
      'BLUE',
    );
  });

  for (final (pattern, problem) in [
    ('a)', 'Unmatched )'),
    ('[abc', 'Unterminated character class'),
    (r'abc\', 'Trailing backslash'),
    ('(?foo)', 'Unsupported group'),
    ('(abc', 'Unmatched ('),
    ('[z-a]', 'invalid regexp'),
  ]) {
    test(
      'reports malformed parameter pattern /$pattern/ during registration',
      () {
        expect(
          () => load([ParameterType.single('code', pattern, (s) => s)]),
          throwsGlueError(allOf(contains('/$pattern/'), contains(problem))),
        );
      },
    );
  }

  test(
    'positional checks distinguish adjacent types at every supported arity',
    () {
      void body([
        int? a,
        String? b,
        int? c,
        String? d,
        int? e,
        String? f,
        int? g,
        String? h,
        int? i,
        String? j,
        int? k,
        String? l,
      ]) {}
      for (var arity = 1; arity <= 12; arity++) {
        for (var index = 0; index < arity; index++) {
          final position = 'argument ${index + 1} of $arity';
          expect(
            acceptsAt<int>(body, index, arity),
            index.isEven,
            reason: position,
          );
          expect(
            acceptsAt<String>(body, index, arity),
            index.isOdd,
            reason: position,
          );
        }
      }
      expect(hasArity(body, 13), isFalse);
      expect(acceptsAt<int>(body, 12, 12), isFalse);
    },
  );

  test(
    'bad parameter patterns are collected in definition order with locations',
    () {
      expect(
        () => load([
          for (final pattern in <Object>[
            ['ok', 1],
            <String>[],
            '[',
          ])
            ParameterType<String>('bad', pattern, (String s) => s),
        ]),
        throwsA(
          isA<GlueException>().having(
            (e) => '$e',
            'diagnostics',
            matches(
              RegExp(
                r'3 problems.*regexp must be a String.*support_code_library_test.dart:\d+.*regexp must not be empty.*invalid regexp /\[/',
                dotAll: true,
              ),
            ),
          ),
        ),
      );
      expect(
        '${GlueException([const GlueError('no source')])}',
        'Invalid Cucumber glue (1 problem):\n\n- no source',
      );
    },
  );

  test('diagnostics distinguish glue kinds even with identical names', () {
    final cell = DataTableType<Color>.cell(
      Color.new,
      replaceWithEmptyString: '[blank]',
    );
    final table = DataTableType<Color>.table((t) => Color(t.cell(0, 0)));
    final entry = DataTableType<({String name})>.entry(
      (e) => (name: e['name']!),
    );
    expect(cell.replaceWithEmptyString, '[blank]');
    expect(
      () => load([
        cell,
        table,
        cell,
        table,
        entry,
        entry,
        After((int x, int y) {}, name: 'finish'),
        BeforeStep((int x, int y) {}, name: 'prepare'),
        When('x {int}', () {}),
        Then('x {int}', () {}),
        AfterAll((int n) {}, name: 'cleanup'),
      ]),
      throwsGlueError(
        allOf([
          contains('DataTableType<Color>.cell'),
          contains('DataTableType<Color>.table'),
          contains('>.entry'),
          contains('After(finish)'),
          contains('BeforeStep(prepare)'),
          contains("When('x {int}')"),
          contains("Then('x {int}')"),
          contains('AfterAll(cleanup)'),
        ]),
      ),
    );
    expect(HookKind.values.where((k) => k.isStep), [
      HookKind.beforeStep,
      HookKind.afterStep,
    ]);
  });

  test(
    'valid native expressions with unsupported capture syntax diagnose the step',
    () {
      expect(
        () => load([Given(RegExp(r'\k<'), () {})]),
        throwsGlueError(
          contains(
            'invalid regular expression: Cannot determine capture groups',
          ),
        ),
      );
    },
  );

  group('step definitions', () {
    test('accept bodies with and without the World', () {
      final library = load<ShopWorld>([
        Given('a', () {}),
        Given('b {int}', (int n) {}),
        Given('c {int}', (ShopWorld w, int n) {}),
        Given('d', (DataTable t) {}),
        Given('e', (World w, DocString d, DataTable t) {}),
      ]);
      final layouts = {
        for (final step in library.stepDefinitions)
          step.expression.patternSource: [
            for (final l in step.layouts)
              if (l.problem == null) (l.world, l.multilineCount),
          ],
      };
      expect(layouts['a'], [(false, 0)]);
      expect(layouts['b {int}'], [(false, 0)]);
      expect(layouts['c {int}'], [(true, 0)]);
      expect(layouts['d'], [(false, 1)]);
      expect(layouts['e'], [(true, 2)]);
    });

    test('reject impossible arities', () {
      expect(
        () => load([Given('a {int} {int}', (int a) {})]),
        throwsGlueError(contains('must take the 2 expression arguments')),
      );
      expect(
        () => load([Given('a', (int a, int b, int c, int d) {})]),
        throwsGlueError(contains('it takes 4 parameters')),
      );
      expect(
        () => load([Given('a', ({required int x}) {})]),
        throwsGlueError(contains('named parameters')),
      );
    });

    test('reject parameters that do not accept the expression types', () {
      expect(
        () => load([Given('I have {int} cukes', (String n) {})]),
        throwsGlueError(contains('parameter 1 must accept int')),
      );
      expect(
        () => load<ShopWorld>([Given('a {int}', (OtherWorld w, int n) {})]),
        throwsGlueError(contains('must accept the World (ShopWorld)')),
      );
      expect(
        () => load([Given(RegExp(r'^(\d+) and (.*)$'), (int a, int b) {})]),
        throwsGlueError(contains('parameter 2 must accept String')),
      );
    });

    test('type regular expression groups by parameter type', () {
      final library = load([
        Given(RegExp(r'^(\d+) cukes$'), (int n) {}),
        Given(RegExp(r'^(.*) things$'), (String s) {}),
        Given(RegExp(r'^(x+)$'), (String s) {}),
      ]);
      expect(
        [
          for (final s in library.stepDefinitions)
            s.expression.parameterTypes.single?.name,
        ],
        ['int', '', null],
      );
    });

    test('repeated patterns on one parameter type are unambiguous', () {
      final library = load([
        ParameterType<Color>('color', [
          'red',
          RegExp('red'),
        ], (String s) => Color(s)),
        Given(RegExp(r'^(red)$'), (Color color) {}),
      ]);
      expect(
        library.stepDefinitions.single.expression.parameterTypes.single?.name,
        'color',
      );
    });

    test('reject invalid expressions and expression types', () {
      expect(
        () => load([Given('a (b', () {})]),
        throwsGlueError(contains("The '(' does not have a matching ')'")),
      );
      expect(
        () => load([Given(_UnsupportedPattern(), () {})]),
        throwsGlueError(contains('must be a String or a RegExp')),
      );
    });

    test('explain optional and required named parameters', () {
      expect(
        () => load([Given('a {int}', ([int n = 0]) {})]),
        throwsGlueError(contains('only required positional parameters')),
      );
      expect(
        () => load([Before(({required int n}) {})]),
        throwsGlueError(contains('required named parameters')),
      );
    });

    test('report undefined parameter types instead of failing', () {
      final library = load([Given('{airport} is closed', (Object a) {})]);
      expect(library.stepDefinitions, isEmpty);
      expect(library.undefinedParameterTypes.single.name, 'airport');
      expect(
        library.envelopes.single.undefinedParameterType?.expression,
        '{airport} is closed',
      );
    });

    test('collect every problem', () {
      expect(
        () => load([Given('a {int}', () {}), Before(() {}, tags: 'a and')]),
        throwsA(
          isA<GlueException>().having((e) => e.errors, 'errors', hasLength(2)),
        ),
      );
    });
  });

  group('parameter types', () {
    test('can be used before they are defined', () {
      final library = load([
        Given('{color} light', (Color c) {}),
        ParameterType<Color>('color', 'red|green', (String s) => Color(s)),
      ]);
      expect(library.stepDefinitions, hasLength(1));
      expect(library.envelopes.map((e) => e.parameterType != null), [
        false,
        true,
      ], reason: 'messages keep definition order');
    });

    test('check transformers', () {
      expect(
        () => load([
          ParameterType<Color>('color', '(r)(g)', (String s) => Color(s)),
        ]),
        throwsGlueError(contains('must take 2 String parameters')),
      );
      expect(
        () => load([
          ParameterType<Color>('color', 'red', (int s) => Color('$s')),
        ]),
        throwsGlueError(contains('parameter 1 must accept a String')),
      );
      expect(
        () => load<ShopWorld>([
          ParameterType<Color>(
            'color',
            'red',
            (OtherWorld w, String s) => Color(s),
          ),
        ]),
        throwsGlueError(contains('must accept the World')),
      );
      load<ShopWorld>([
        ParameterType<Color>(
          'color',
          'red',
          (ShopWorld w, String s) => Color(s),
        ),
      ]);
    });

    test('reject duplicates and invalid regular expressions', () {
      for (final (pattern, flag) in <(Object, String)>[
        (RegExp('.', unicode: true), 'u'),
        (['red', RegExp('.', dotAll: true)], 's'),
        (RegExp('.', multiLine: true), 'm'),
      ]) {
        final type = ParameterType<Color>('color', pattern, Color.new);
        expect(
          () => load([type]),
          throwsA(
            isA<GlueException>()
                .having(
                  (e) => e.errors.single.source,
                  'source',
                  same(type.source),
                )
                .having(
                  (e) => e.errors.single.message,
                  'flag',
                  contains("flag '$flag'"),
                ),
          ),
        );
      }
      expect(
        () => load([
          ParameterType<Color>('color', 'red', (String s) => Color(s)),
          ParameterType<Color>('color', 'blue', (String s) => Color(s)),
        ]),
        throwsGlueError(
          contains('There is already a parameter type with name color'),
        ),
      );
      expect(
        () => load([
          ParameterType<Color>(
            'color',
            RegExp('red', caseSensitive: false),
            (String s) => Color(s),
          ),
        ]),
        throwsGlueError(contains("can't use flag 'i'")),
      );
      expect(
        () => load([ParameterType<int>('int', r'\d+', int.parse)]),
        throwsGlueError(
          contains('There is already a parameter type with name int'),
        ),
      );
    });

    test('single infers the result type used for step validation', () {
      final color = ParameterType.single('color', 'red', Color.new);
      expect(
        () => load([color, Given('{color}', (String value) {})]),
        throwsGlueError(contains('parameter 1 must accept Color')),
      );
    });

    test('check steps against the declared type', () {
      expect(
        () => load([
          ParameterType<Color>('color', 'red', (String s) => Color(s)),
          Given('{color}', (String s) {}),
        ]),
        throwsGlueError(contains('parameter 1 must accept Color')),
      );
    });
  });

  group('hooks', () {
    test('an untyped World defers a concrete hook parameter to execution', () {
      final library = load<Object>([Before((ShopWorld world) {})]);
      expect(library.beforeHooks.single.layout, HookLayout.world);
    });
    test('resolve their bodies', () {
      final library = load<ShopWorld>([
        Before(() {}),
        Before((ShopWorld w) {}),
        Before((Scenario s) {}),
        Before((ShopWorld w, Scenario s) {}),
        AfterStep((Step s) {}),
        BeforeAll((TestRun r) {}),
      ]);
      expect(library.beforeHooks.map((h) => h.layout), [
        HookLayout.none,
        HookLayout.world,
        HookLayout.context,
        HookLayout.worldAndContext,
      ]);
      expect(library.afterStepHooks.single.layout, HookLayout.context);
      expect(library.beforeAllHooks.single.layout, HookLayout.context);
    });

    test('reject other bodies', () {
      expect(
        () => load<ShopWorld>([Before((int x) {})]),
        throwsGlueError(contains('must be one of')),
      );
      expect(
        () => load([BeforeAll((Scenario s) {})]),
        throwsGlueError(contains('() or (TestRun)')),
      );
      expect(
        () => load([AfterStep((Scenario s, Step x, int y) {})]),
        throwsGlueError(contains('must be one of')),
      );
    });

    test('are sorted by order, then definition index (ADR-0014)', () {
      final library = load([
        Before(() {}, name: 'b1'),
        Before(() {}, name: 'b2', order: -1),
        Before(() {}, name: 'b3'),
        After(() {}, name: 'a1'),
        After(() {}, name: 'a2'),
        After(() {}, name: 'a3', order: 10),
        AfterAll(() {}, name: 'z1'),
        AfterAll(() {}, name: 'z2'),
      ]);
      expect(library.beforeHooks.map((h) => h.glue.name), ['b2', 'b1', 'b3']);
      expect(library.afterHooks.map((h) => h.glue.name), ['a3', 'a2', 'a1']);
      expect(library.afterAllHooks.map((h) => h.glue.name), ['z2', 'z1']);
    });

    test('report a trailing escape in a tag expression', () {
      expect(
        () => load([Before(() {}, tags: r'@a\')]),
        throwsGlueError(contains('Illegal escape')),
      );
    });

    test('evaluate tag expressions', () {
      final hook = load([
        Before(() {}, tags: '@a and not @b'),
      ]).beforeHooks.single;
      expect(hook.appliesTo(['@a']), isTrue);
      expect(hook.appliesTo(['@a', '@b']), isFalse);
      expect(hook.toMessage().tagExpression, '@a and not @b');
    });
  });

  group('data table and doc string types', () {
    test('reject conflicting registrations', () {
      expect(
        () => load([
          DataTableType<Color>.entry((e) => Color(e['name']!)),
          DataTableType<Color>.row((r) => Color(r.first)),
        ]),
        throwsGlueError(contains('already a data table type')),
      );
      expect(
        () => load([
          DocStringType<Color>(Color.new, contentType: 'json'),
          DocStringType<Color>(Color.new, contentType: 'json'),
        ]),
        throwsGlueError(contains('already a doc string type')),
      );
      load([
        DataTableType<Color>.entry((e) => Color(e['name']!)),
        DataTableType<Color>.cell(Color.new),
        DocStringType<Color>(Color.new, contentType: 'json'),
        DocStringType<Color>(Color.new),
      ]);
    });
  });
}
