import 'dart:async';

import 'package:cucumber/cucumber.dart';

void main() => cucumber(
  features: ['features/more/other.feature:3'],
  glue: [Given('a step passes', () => Completer<void>().future)],
  plugins: ['message:build/cucumber/timeout.ndjson'],
);
