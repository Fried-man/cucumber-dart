import 'dart:async';

import 'package:cucumber_flutter/cucumber_flutter.dart';

void main() => cucumberWidgets(
  features: ['features/outcomes.feature:5'],
  glue: [
    Given('the counter is shown', () {
      Timer(const Duration(days: 1), () {});
    }),
    When('I tap the button', () {}),
    Then('the counter shows {string}', (String count) {}),
  ],
);
