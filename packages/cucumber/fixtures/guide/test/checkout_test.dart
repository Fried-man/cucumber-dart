import 'package:cucumber/cucumber.dart';

import 'support/options.dart';

void main() => CucumberSuite(
  shopOptions.merge(
    CucumberOptions(features: ['features/checkout.feature'], retry: 1),
  ),
).declare();
