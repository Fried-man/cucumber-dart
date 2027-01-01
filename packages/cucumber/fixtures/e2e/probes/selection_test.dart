import 'package:cucumber/cucumber.dart';
import 'package:test/test.dart';

void main() {
  final collector = CollectingPlugin();
  var closes = 0;
  // Teardowns run in reverse registration order, after the host has awaited
  // completion of both plugins.
  tearDownAll(() {
    expect(collector.isClosed, isTrue);
    expect(closes, 1);
    if (collector.envelopes.isEmpty) print('closed without messages');
  });
  cucumber(
    features: ['features/more/other.feature'],
    observers: [
      collector,
      CallbackPlugin(
        (_) {},
        onClose: () async {
          await Future<void>.delayed(Duration.zero);
          closes++;
        },
      ),
    ],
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
