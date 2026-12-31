import 'package:cucumber_core/src/expressions/parameter_types.dart';
import 'package:cucumber_expressions/cucumber_expressions.dart' as ce;
import 'package:test/test.dart';

void main() {
  test('rejects unsupported expression values before parsing', () {
    expect(() => ParameterTypes().compile(42), throwsArgumentError);
  });

  test(
    'the expression registry preserves raw captures for World-aware conversion',
    () {
      final types = ParameterTypes();
      const pattern = r'([A-Z]+)-(\d+)';
      types.define(
        ParameterTypeDefinition(
          name: 'sku',
          regexps: [pattern],
          typeName: 'String',
          witness: const TypeWitness<String>(),
          transform: (values, world) => values.join(),
        ),
        [pattern],
      );
      final expression = ce.createCucumberExpression(
        'buy {sku}',
        types.expressionRegistry,
      );
      expect(expression.match('buy ABC-42')!.single.getValue(), ['ABC', '42']);
      expect(types.byName('sku')!.witness.isNullable, isFalse);
    },
  );

  test(
    'ambiguous legacy escapes cannot silently shift expression arguments',
    () {
      final types = ParameterTypes();
      for (final (name, pattern) in [('left', r'\k<'), ('right', '>')]) {
        types.define(
          ParameterTypeDefinition(
            name: name,
            regexps: [pattern],
            typeName: 'String',
            witness: const TypeWitness<String>(),
            transform: (values, world) => values.single,
          ),
          [pattern],
        );
      }
      expect(
        () => types.compile('{left}{right}'),
        throwsA(
          isA<ce.CucumberExpressionException>().having(
            (e) => e.message,
            'diagnostic',
            contains('1 capture groups but 2 parameter types'),
          ),
        ),
      );
    },
  );

  test('resolves parameters in order before matching, ignoring escapes', () {
    final expression = ParameterTypes().compile(
      r'I have {int} \{x} {} {word}(s) and {int} more',
    );
    expect(expression.parameterTypes.map((type) => type!.name), [
      'int',
      '',
      'word',
      'int',
    ]);
    expect(
      expression.match('I have 2 {x} big apples and 3 more'),
      hasLength(4),
    );
  });

  test('compiles Cucumber Expressions with offsets for every argument', () {
    final expression = ParameterTypes().compile('I have {int} {string} cukes');
    final arguments = expression.match('I have 42 "red" cukes')!;
    expect(
      [for (final a in arguments) a.parameterType!.name],
      ['int', 'string'],
    );
    expect([for (final a in arguments) a.group.start], [7, 10]);
    expect(arguments[1].group.values, ['red', null]);
    expect(expression.match('I have many cukes'), isNull);
    expect(expression.isRegularExpression, isFalse);
  });

  test('built-in transformers return non-nullable values', () async {
    final types = ParameterTypes();
    Future<Object?> transform(String name, List<String?> values) async =>
        types.byName(name)!.transform(values, Object());
    expect(await transform('int', ['-3']), -3);
    expect(await transform('float', ['1.5']), 1.5);
    expect(await transform('biginteger', ['9']), BigInt.from(9));
    expect(await transform('string', [null, r"it\'s"]), "it's");
    expect(await transform('string', [null, null]), isNull);
    expect(await transform('string', ['', null]), '');
    expect(types.byName('int')!.witness.type, int);
  });

  test('all upstream built-ins retain their non-nullable glue types', () {
    final types = ParameterTypes();
    expect(
      {for (final t in types.all) t.name: t.witness.type},
      {
        'int': int,
        'byte': int,
        'short': int,
        'long': int,
        'float': double,
        'double': double,
        'biginteger': BigInt,
        'bigdecimal': String,
        'word': String,
        'string': String,
        '': String,
      },
    );
    expect(
      types.compile(RegExp(r'^(\d+)$')).parameterTypes.single!.name,
      'int',
    );
  });

  test('reports undefined parameter types', () {
    expect(
      () => ParameterTypes().compile('{airport} is closed'),
      throwsA(
        isA<ce.UndefinedParameterTypeException>().having(
          (e) => e.undefinedParameterTypeName,
          'name',
          'airport',
        ),
      ),
    );
  });

  test('rejects regular expression groups matching several types', () {
    final types = ParameterTypes();
    expect(
      () => types.compile(
        RegExp(
          r'^('
          r'[-+]?(?:\d+(?:\.\d+)?|\.\d+)(?:[E][+-]?\d+)?'
          r')$',
        ),
      ),
      throwsA(isA<ce.AmbiguousParameterTypeException>()),
    );
  });
}
