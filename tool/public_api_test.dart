import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:test/test.dart';

import 'public_api.dart';

void main() {
  test('resolved exports and declaration contracts are both checked', () async {
    final barrel = File('tool/barrel.dart').absolute.uri.toFilePath();
    final source = File('tool/source.dart').absolute.uri.toFilePath();
    const original = '''
import 'package:meta/meta.dart';
enum Outcome { success, failure }
extension Shared<T extends Object> on List<T> {
  T choose({int retry = 0}) => first;
}
class Hidden {}
@internal class Internal {}
abstract interface class Host<T extends Object> {
  void submit(T value, {int retry = 0, required void Function(String?) onDone});
}
final class Value {
  const Value({required this.name});
  final String name;
  @internal int get detail => 0;
  int get _private => 0;
}
''';
    Future<ApiSnapshot> read(String text, {String filter = 'hide Hidden'}) {
      final files = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE)
        ..setOverlay(
          barrel,
          content: "export 'source.dart' $filter;",
          modificationStamp: 1,
        )
        ..setOverlay(source, content: text, modificationStamp: 1);
      return publicApi({'barrel': barrel}, resourceProvider: files);
    }

    final first = await read(original);
    final declarations = first['declarations']!;
    expect(first['libraries']!['barrel'], hasLength(4));
    expect(declarations, hasLength(4));
    final signatures = declarations.values.expand((e) => e).join('\n');
    expect(signatures, contains('values: success, failure'));
    expect(
      signatures,
      contains('extension Shared<T extends Object> on List<T>'),
    );
    expect(signatures, contains('T choose({int retry = 0})'));
    expect(
      signatures,
      contains('abstract interface class Host<T extends Object>'),
    );
    expect(
      signatures,
      contains(
        'abstract void submit(T value, {int retry = 0, required void Function(String?) onDone})',
      ),
    );
    expect(signatures, contains('const Value({required String name})'));
    expect(signatures, contains('final String name'));
    expect(signatures, isNot(contains('detail')));
    expect(signatures, isNot(contains('_private')));
    expect(await read(original.replaceAll('=> 0;', '=> 1;')), first);
    final changed = await read(
      original
          .replaceFirst('success, failure', 'failure, success')
          .replaceAll('retry = 0', 'retry = 1')
          .replaceFirst('String?', 'String')
          .replaceFirst('required this.name', 'this.name = ""'),
    );
    expect(changed['libraries'], first['libraries']);
    for (final key in declarations.keys) {
      expect(changed['declarations']![key], isNot(declarations[key]));
    }
    final restricted = await read(original, filter: 'show Value');
    expect(restricted['libraries']!['barrel'], hasLength(1));
  });

  for (final package in ['cucumber', 'cucumber_flutter']) {
    test('$package consumer diagnostics match exactly', () async {
      // Give snippets the real consumer's package config and analysis options
      // without copying invalid Dart into an analyzed directory.
      final path = File(
        'packages/$package/test/api_contract_test.dart',
      ).absolute.uri.toFilePath();
      final source = File(
        'tool/consumers/$package.dart.txt',
      ).readAsStringSync();
      final provider = OverlayResourceProvider(
        PhysicalResourceProvider.INSTANCE,
      )..setOverlay(path, content: source, modificationStamp: 1);
      final contexts = AnalysisContextCollection(
        includedPaths: [path],
        resourceProvider: provider,
      );
      addTearDown(contexts.dispose);
      final session = contexts.contextFor(path).currentSession;
      final unit = await session.getResolvedUnit(path) as ResolvedUnitResult;
      final expected = <String>[];
      for (final (index, line) in source.split('\n').indexed) {
        if (line.contains('// expect: ')) {
          for (final code in line.split('// expect: ').last.trim().split(' ')) {
            expected.add('${index + 1}:$code');
          }
        }
      }
      expect(expected, isNotEmpty);
      final actual = [
        for (final diagnostic in unit.diagnostics)
          '${unit.lineInfo.getLocation(diagnostic.offset).lineNumber}:${diagnostic.diagnosticCode.lowerCaseName}',
      ];
      expect(
        actual,
        unorderedEquals(expected),
        reason: unit.diagnostics.join('\n'),
      );
    });
  }
}
