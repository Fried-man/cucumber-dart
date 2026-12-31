import 'dart:io';

import 'package:test/test.dart';

import 'coverage.dart' as coverage;
import 'lcov.dart';

const _sources = {'lib/src/a.dart': 'first\nsecond\n'};
const _report = '''SF:lib/src/a.dart
DA:1,1
DA:2,0
LF:2
LH:1
BRDA:1,0,0,0
BRDA:2,0,0,1
end_of_record
''';

void main() {
  for (final (description, text) in [
    ('empty', ''),
    ('truncated', _report.split('end_of_record').first),
    ('duplicate source', _report + _report),
    ('duplicate line', _report.replaceFirst('DA:2', 'DA:1')),
    ('duplicate branch', _report.replaceFirst('BRDA:2', 'BRDA:1')),
    ('missing branches', _report.replaceAll(RegExp('BRDA:.*\n'), '')),
    ('incompatible branch ID', _report.replaceFirst('1,0,0,0', '1,1,0,0')),
    ('invalid counts', _report.replaceFirst('DA:1,1', 'DA:1,-1')),
    ('unknown taken count', _report.replaceFirst('1,0,0,0', '1,0,0,-')),
    ('outside source', _report.replaceFirst('BRDA:2', 'BRDA:3')),
    ('wrong total', _report.replaceFirst('LH:1', 'LH:2')),
    ('extra total', _report.replaceFirst('LF:2', 'LF:2\nLF:3')),
    ('path traversal', _report.replaceFirst('lib/', '../lib/')),
    ('unknown field', _report.replaceFirst('DA:2', 'OTHER:2')),
  ]) {
    test('rejects $description', () {
      expect(
        () => readLcov('fixture', text, _sources, Counts(), Counts()),
        throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
      );
    });
  }

  test('matrix checks each producer before combining line hits', () async {
    final temp = Directory.systemTemp.createTempSync('coverage_test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final package = Directory('${temp.path}/cucumber')..createSync();
    File('${package.path}/lib/src/a.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(_sources.values.single);
    Future<ProcessResult> combine() => Process.run(
      Platform.resolvedExecutable,
      [File('tool/coverage.dart').absolute.path, '--combined'],
      workingDirectory: package.path,
    );

    void write(String id, String text) {
      final path = '${package.path}/coverage/$id/lcov';
      File('$path.info')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      File('$path.json').writeAsStringSync(provenance(_sources, text, id));
    }

    final unix = _report.replaceFirst('BRDA:1,0,0,0', 'BRDA:1,0,0,1');
    write('linux-3.14.0', unix);
    write('macos-3.14.0', unix);
    write(
      'windows-3.14.0',
      unix.replaceFirst('DA:2,0', 'DA:2,1').replaceFirst('LH:1', 'LH:2'),
    );
    final missing = await combine();
    expect(missing.exitCode, isNonZero);
    expect(missing.stderr, contains('lcov.info'));

    write('linux-3.9.0', _report);
    final uncovered = await combine();
    expect(uncovered.exitCode, isNonZero);
    expect(uncovered.stderr, contains('lib/src/a.dart:1'));

    write('linux-3.9.0', unix);
    final complete = await combine();
    expect(complete.exitCode, 0, reason: '${complete.stderr}');
    expect(complete.stdout, contains('2/2 combined lines'));

    File('${package.path}/lib/src/a.dart').writeAsStringSync('new\nsecond\n');
    final stale = await combine();
    expect(stale.exitCode, isNonZero);
    expect(stale.stderr, contains('Stale or incompatible'));
  });

  test('missing generated, CLI and newly executable libraries fail', () {
    for (final path in [
      'lib/src/new.g.dart',
      'bin/new.dart',
      'lib/hosting.dart',
    ]) {
      expect(
        () => readLcov(
          'fixture',
          _report,
          {..._sources, path: 'void main() {}'},
          Counts(),
          Counts(),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'missing file',
            contains(path),
          ),
        ),
      );
    }
  });

  test('preserves zero-only locations across processes and path styles', () {
    final lines = Counts();
    final branches = Counts();
    readLcov('main', _report, _sources, lines, branches);
    readLcov(
      'child',
      _report
          .replaceFirst('lib/src/', r'..\..\lib\src\')
          .replaceFirst('DA:2,0\n', '')
          .replaceFirst('LF:2', 'LF:1')
          .replaceFirst('BRDA:1,0,0,0\n', ''),
      _sources,
      lines,
      branches,
      prefix: '../../',
    );
    expect(lines.missed, {'lib/src/a.dart:2'});
    expect(branches.missed, {'lib/src/a.dart:1'});
    expect(() => branches.check('branches'), throwsStateError);
    expect(() => lines.check('lines'), throwsStateError);
    readLcov(
      'other',
      _report
          .replaceFirst('DA:2,0', 'DA:2,1')
          .replaceFirst('LH:1', 'LH:2')
          .replaceFirst('1,0,0,0', '1,0,0,1'),
      _sources,
      lines,
      branches,
    );
    lines.check('lines');
    branches.check('branches');
  });

  test('provenance binds source text, report bytes and SDK identity', () {
    final stamp = provenance(_sources, _report, 'linux-3.9.0');
    expect(provenance(_sources, _report, 'linux-3.14.0'), isNot(stamp));
    expect(provenance(_sources, '$_report\n', 'linux-3.9.0'), isNot(stamp));
    expect(
      provenance({'lib/src/a.dart': 'changed'}, _report, 'linux-3.9.0'),
      isNot(stamp),
    );
  });

  test('formatter cannot lose zero hits or change observed locations', () {
    final expected = Counts()..addVmHits('lib/src/a.dart', [1, 1, 2, 0]);
    for (final pairs in [
      [1, 1],
      [1, 1, 3, 0],
      [1, 1, 2, 1],
    ]) {
      expect(
        () => expected.verify(Counts()..addVmHits('lib/src/a.dart', pairs)),
        throwsStateError,
      );
    }
    for (final pairs in [
      [1],
      [1, -1],
      [1, 1, 1, 0],
    ]) {
      expect(() => Counts().addVmHits('a.dart', pairs), throwsFormatException);
    }
  });

  test('failed subprocess aborts before aggregation', () async {
    final temp = Directory.systemTemp.createTempSync('coverage_exit');
    addTearDown(() => temp.deleteSync(recursive: true));
    final script = File('${temp.path}/failed.dart')
      ..writeAsStringSync("import 'dart:io'; void main() { exitCode = 17; }");
    await expectLater(
      coverage.runChecked(Platform.resolvedExecutable, [script.path]),
      throwsA(
        isA<ProcessException>().having((e) => e.errorCode, 'exit code', 17),
      ),
    );
  });
}
