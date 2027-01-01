import 'package:cucumber/cucumber.dart';

import 'support/options.dart';
import 'support/scenario_counter.dart';

void main() => CucumberSuite(
  shopOptions.merge(
    CucumberOptions(
      features: ['features/cart.feature'],
      observers: [ScenarioCounter()],
    ),
  ),
).declare();
