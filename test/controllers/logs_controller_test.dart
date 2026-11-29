import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/src/controllers/logs_controller.dart';

void main() {
  test('collects lines polled from the backend', () async {
    var polls = 0;
    final controller = LogsController(
      read: () async {
        polls++;
        return polls == 1 ? const ['first'] : const <String>[];
      },
    );
    addTearDown(controller.dispose);

    controller.start();
    await pumpEventQueue();

    expect(controller.lines, ['first']);
    expect(controller.revision, 1);

    controller.stop();
  });

  test('keeps only the newest lines up to the cap', () async {
    final controller = LogsController(
      read: () async => const ['a', 'b', 'c', 'd'],
      maxLines: 2,
    );
    addTearDown(controller.dispose);

    controller.start();
    await pumpEventQueue();

    expect(controller.lines, ['c', 'd']);
    controller.stop();
  });

  test('pauses polling while the app is in the background', () async {
    final controller = LogsController(read: () async => const <String>[]);
    addTearDown(controller.dispose);

    controller.start();
    expect(controller.isPolling, isTrue);

    controller.setAppResumed(false);
    expect(controller.isPolling, isFalse);

    controller.setAppResumed(true);
    expect(controller.isPolling, isTrue);

    controller.stop();
    expect(controller.isPolling, isFalse);
  });

  test('a failing read does not throw or stop polling', () async {
    final controller = LogsController(
      read: () async => throw StateError('bridge not ready'),
    );
    addTearDown(controller.dispose);

    controller.start();
    await pumpEventQueue();

    expect(controller.lines, isEmpty);
    expect(controller.isPolling, isTrue);
    controller.stop();
  });

  test('clear empties the buffer', () async {
    final controller = LogsController(read: () async => const ['line']);
    addTearDown(controller.dispose);

    controller.start();
    await pumpEventQueue();
    controller.clear();

    expect(controller.lines, isEmpty);
    controller.stop();
  });
}
