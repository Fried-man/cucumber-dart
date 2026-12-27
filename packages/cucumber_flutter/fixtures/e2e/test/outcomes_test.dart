@Retry(1)
library;

import 'package:cucumber_flutter/cucumber_flutter.dart';
import 'package:flutter_test/flutter_test.dart' show Retry;
import 'package:flutter_test/flutter_test.dart' show expect, find, findsNothing;
import 'package:cucumber_flutter_e2e/counter.dart';

import 'steps.dart';

void main() => cucumberWidgets(
  features: ['features/outcomes.feature'],
  glue: glue,
  retry: 1,
  resetForRetry: (tester) async {
    expect(find.byType(Counter), findsNothing);
  },
);
