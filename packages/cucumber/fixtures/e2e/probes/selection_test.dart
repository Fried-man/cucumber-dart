import 'package:cucumber/cucumber.dart';
import 'package:test/test.dart';

void main() {
  cucumber(
    features: ['features/more/other.feature'],
    glue: [
      BeforeAll(() {
        print('setup ran');
        throw StateError('unexpected setup');
      }),
      AfterAll(() => throw StateError('unexpected cleanup')),
      Given('a step passes', () {}),
    ],
  );
  test('unrelated', () {});
}
