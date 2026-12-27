@Retry(1)
library;

import 'package:cucumber_flutter/cucumber_flutter.dart';
import 'package:flutter_test/flutter_test.dart' show Retry;

import 'steps.dart';

void main() => cucumberWidgets(
  features: ['features/outcomes.feature'],
  glue: glue,
  retry: 1,
);
