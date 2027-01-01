import 'package:cucumber/cucumber.dart';
import 'package:test/test.dart';

void main() {
  for (final hook in [true, false]) {
    group(hook ? 'hook' : 'observer', () {
      cucumber(
        features: ['features/more/other.feature:3'],
        order: 'random:42',
        glue: [
          Given('a step passes', () {}),
          if (hook) AfterAll(() => throw StateError('cleanup failed')),
        ],
        observers: [
          if (!hook)
            CallbackPlugin(
              (_) {},
              onClose: () => throw StateError('writer failed'),
            ),
        ],
      );
    });
  }
}
