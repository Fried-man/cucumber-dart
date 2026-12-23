import 'dart:io';
import 'dart:isolate';

import 'package:cucumber_html_formatter/cucumber_html_formatter.dart';
import 'package:package_config/package_config.dart';

/// Creates the upstream writer with the assets bundled alongside Cucumber.
///
/// The formatter's Git checkout does not contain its generated assets.
MessagesToHtmlWriter openHtmlReport(StringSink sink) {
  final library = _resolveLibrary();
  if (library == null) {
    throw StateError('Cannot locate the bundled Cucumber HTML report assets.');
  }
  final assets = Directory.fromUri(
    library.resolve('../assets/html_formatter/'),
  );
  return MessagesToHtmlWriter(sink, assetsPath: assets.path);
}

Uri? _resolveLibrary() {
  final uri = Uri.parse('package:cucumber/cucumber.dart');
  try {
    final library = Isolate.resolvePackageUriSync(uri);
    if (library != null && library.isScheme('file')) return library;
  } on UnsupportedError {
    // The Flutter test engine does not implement package URI resolution.
  }

  var directory = Directory.current;
  while (true) {
    final config = File.fromUri(
      directory.uri.resolve('.dart_tool/package_config.json'),
    );
    if (config.existsSync()) {
      final packages = PackageConfig.parseString(
        config.readAsStringSync(),
        config.uri,
      );
      final library = packages.resolve(uri);
      if (library != null && library.isScheme('file')) return library;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) return null;
    directory = parent;
  }
}
