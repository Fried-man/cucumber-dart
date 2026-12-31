import 'package:cucumber_flutter/cucumber_flutter.dart';

void main() => cucumberWidgets(
  features: ['features/outcomes.feature:5'],
  retry: 1,
  resetForRetry: (_) async => throw StateError('application reset failed'),
  glue: [
    Before.scenario((scenario) => scenario.log('setup ${scenario.attempt}')),
    Given('the counter is shown', () => throw StateError('retry me')),
    When('I tap the button', () {}),
    Then('the counter shows {string}', (String count) {}),
    After.scenario((scenario) => scenario.log('cleanup ${scenario.attempt}')),
  ],
);
