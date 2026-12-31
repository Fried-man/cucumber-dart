import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cucumber/src/merge_lock.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/dart_test_runner.dart' show cucumberPackageDirectory;

/// Simulates a competing isolate releasing its guard between exists and stat.
class _ReleasedGuard implements File {
  _ReleasedGuard(this.file);
  final File file;

  @override
  void createSync({bool recursive = false, bool exclusive = false}) =>
      file.createSync(recursive: recursive, exclusive: exclusive);

  @override
  bool existsSync() => file.existsSync();

  @override
  DateTime lastModifiedSync() {
    file.deleteSync();
    return file.lastModifiedSync();
  }

  @override
  void deleteSync({bool recursive = false}) =>
      file.deleteSync(recursive: recursive);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnavailableLock implements RandomAccessFile {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  final failure = const FileSystemException('locking unsupported');
  bool closed = false;

  @override
  Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) async => throw failure;

  @override
  Future<void> close() async => closed = true;
}

class _LockFile implements File {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  _LockFile(this.file, this.handle);
  final File file;
  final _UnavailableLock handle;

  @override
  Directory get parent => file.parent;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      handle;
}

/// Takes the lock [rounds] times, logging `in <name>` and `out <name>` to
/// [log] around a short critical section.
Future<void> _contend(String lockPath, String log, String name, int rounds) =>
    Isolate.run(() async {
      for (var i = 0; i < rounds; i++) {
        await withMergeLock(lockPath, () async {
          File(log).writeAsStringSync('in $name\n', mode: FileMode.append);
          await Future<void>.delayed(const Duration(milliseconds: 15));
          File(log).writeAsStringSync('out $name\n', mode: FileMode.append);
        });
      }
    });

void main() {
  late Directory root;
  late String lockPath;

  setUp(() {
    root = Directory.systemTemp.createTempSync('cucumber_merge_lock_');
    lockPath = p.join(root.path, '.cucumber', 'merge.lock');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'a guard released during the stale check is acquired on retry',
    () async {
      final file = File(lockPath);
      final guard = File('$lockPath.$pid')..createSync(recursive: true);
      final lock = await IOOverrides.runZoned(
        () => MergeLock.acquire(lockPath, pollInterval: Duration.zero),
        createFile: (path) => path == lockPath ? file : _ReleasedGuard(guard),
      );
      expect(guard.existsSync(), isTrue);
      await lock.release();
      expect(guard.existsSync(), isFalse);
    },
  );

  test(
    'an OS lock failure closes the handle and releases the isolate guard',
    () async {
      final handle = _UnavailableLock();
      final file = _LockFile(File(lockPath), handle);
      final guard = File('$lockPath.$pid');
      await expectLater(
        IOOverrides.runZoned(
          () => MergeLock.acquire(lockPath),
          createFile: (path) => path == lockPath ? file : guard,
        ),
        throwsA(same(handle.failure)),
      );
      expect(handle.closed, isTrue);
      expect(guard.existsSync(), isFalse);
    },
  );

  test('an unusable lock path leaves no guard behind', () async {
    Directory(lockPath).createSync(recursive: true);
    await expectLater(
      MergeLock.acquire(lockPath),
      throwsA(isA<FileSystemException>()),
    );
    expect(File('$lockPath.$pid').existsSync(), isFalse);
  });

  test(
    'a directory blocking exclusive guard creation fails instead of waiting forever',
    () async {
      Directory('$lockPath.$pid').createSync(recursive: true);
      await expectLater(
        MergeLock.acquire(lockPath),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(lockPath).existsSync(), isFalse);
    },
  );

  test('release tolerates external removal of the guard', () async {
    final lock = await MergeLock.acquire(lockPath);
    File('$lockPath.$pid').deleteSync();
    await lock.release();
    final next = await MergeLock.acquire(lockPath);
    await next.release();
    expect(File('$lockPath.$pid').existsSync(), isFalse);
  });

  test('creates the lock file and releases its guard', () async {
    final lock = await MergeLock.acquire(lockPath);
    expect(File(lockPath).existsSync(), isTrue);
    expect(File('$lockPath.$pid').existsSync(), isTrue);
    await lock.release();
    await lock.release();
    expect(File('$lockPath.$pid').existsSync(), isFalse);
  });

  test('excludes the isolates of this process from one another', () async {
    final log = p.join(root.path, 'log.txt');
    await Future.wait([
      for (final name in ['a', 'b', 'c', 'd']) _contend(lockPath, log, name, 3),
    ]);
    final lines = File(log).readAsLinesSync();
    expect(lines, hasLength(24));
    for (var i = 0; i < lines.length; i += 2) {
      expect(lines[i], startsWith('in '), reason: lines.join('\n'));
      expect(
        lines[i + 1],
        'out ${lines[i].substring(3)}',
        reason: 'critical sections overlap:\n${lines.join('\n')}',
      );
    }
  });

  test('excludes other processes', () async {
    final lock = await MergeLock.acquire(lockPath);
    final child = await Process.start(Platform.resolvedExecutable, [
      p.join('test', 'support', 'merge_lock_child.dart'),
      lockPath,
    ], workingDirectory: cucumberPackageDirectory);
    final lines = <String>[];
    final waiting = Completer<void>();
    final acquired = Completer<void>();
    child.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
      (line) {
        lines.add(line);
        if (line == 'waiting') waiting.complete();
        if (line == 'acquired') acquired.complete();
      },
    );
    final stderr = child.stderr.transform(utf8.decoder).join();
    try {
      await waiting.future.timeout(const Duration(minutes: 1));
      // The child cannot take the lock while this process holds it.
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(lines, ['waiting'], reason: 'the child took a held lock');
    } finally {
      await lock.release();
    }
    await acquired.future.timeout(const Duration(minutes: 1));
    expect(lines, ['waiting', 'acquired']);
    expect(await child.exitCode, 0, reason: await stderr);
  });

  test('waits for a guard held by another isolate of this process', () async {
    final guard = File('$lockPath.$pid')..createSync(recursive: true);
    var acquired = false;
    final waiting = MergeLock.acquire(lockPath).then((lock) {
      acquired = true;
      return lock;
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(acquired, isFalse);
    guard.deleteSync();
    final lock = await waiting.timeout(const Duration(seconds: 10));
    expect(acquired, isTrue);
    await lock.release();
  });

  test('takes over a stale guard', () async {
    File('$lockPath.$pid')
      ..createSync(recursive: true)
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    final lock = await MergeLock.acquire(
      lockPath,
      staleAfter: const Duration(minutes: 1),
    ).timeout(const Duration(seconds: 10));
    await lock.release();
    expect(File('$lockPath.$pid').existsSync(), isFalse);
  });

  test('withMergeLock releases the lock when the action throws', () async {
    await expectLater(
      withMergeLock(lockPath, () => throw StateError('boom')),
      throwsStateError,
    );
    expect(File('$lockPath.$pid').existsSync(), isFalse);
    expect(await withMergeLock(lockPath, () => 42), 42);
  });
}
