import 'dart:io';

/// Serializes the guide and widget checks across test processes. Both rebuild
/// the example and inspect the same reports after the Flutter process exits.
Future<void> withFlutterExample(
  String directory,
  Future<void> Function() check,
) async {
  // Keep the lock outside build/ so cleaning the example cannot replace it.
  final tools = Directory(directory).parent.uri.resolve('.dart_tool/');
  await Directory.fromUri(tools).create(recursive: true);
  final file = File.fromUri(tools.resolve('example-test.lock'));
  final handle = await file.open(mode: FileMode.append);
  try {
    await handle.lock(FileLock.blockingExclusive);
    await check();
  } finally {
    await handle.close();
  }
}
