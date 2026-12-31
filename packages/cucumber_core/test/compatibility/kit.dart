import 'dart:io';
import 'dart:isolate';

import 'package:cucumber_compatibility_kit/cucumber_compatibility_kit.dart';

final kit = _loadKit();

CompatibilityKit _loadKit() {
  // The upstream release build copies devkit/samples to dart/features.
  // For the Git dependency, redirect just the loader's directory lookup.
  final lib = Isolate.resolvePackageUriSync(
    Uri.parse('package:cucumber_compatibility_kit/'),
  )!;
  final features = Directory.fromUri(lib.resolve('../features/'));
  if (features.existsSync()) return CompatibilityKit();
  final samples = Directory.fromUri(lib.resolve('../../devkit/samples/'));
  return IOOverrides.runZoned(
    CompatibilityKit.new,
    createDirectory: (path) {
      if (path == features.path) return samples;
      throw StateError('Unexpected compatibility kit directory: $path');
    },
  );
}
