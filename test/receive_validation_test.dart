import 'package:flutter_test/flutter_test.dart';
import 'package:sendme/src/state/transfer_controller.dart';

TransferController _controller({String? destination = '/tmp'}) {
  return TransferController(resolveDefaultDestination: () async => destination);
}

void main() {
  test('an empty ticket explains what to do', () async {
    final transfer = _controller();
    addTearDown(transfer.dispose);

    await transfer.startDownloading();

    expect(transfer.isReceiving, isFalse);
    expect(transfer.receiveError, contains('ticket'));
    expect(transfer.receiveError, contains('Paste'));
  });

  test('editing the ticket clears the previous message', () async {
    final transfer = _controller();
    addTearDown(transfer.dispose);

    await transfer.startDownloading();
    expect(transfer.receiveError, isNotNull);

    transfer.ticketController.text = 'blobabc';

    expect(transfer.receiveError, isNull);
  });

  test(
    'a missing destination is reported after the ticket is present',
    () async {
      final transfer = _controller(destination: null);
      addTearDown(transfer.dispose);

      transfer.ticketController.text = 'blobabc';
      await transfer.startDownloading();

      expect(transfer.receiveError, contains('folder'));
    },
  );

  test('the receive bar does not fall back to zero when the export starts', () {
    // Regression: the export phase used to report its own progress from zero,
    // so a finished download snapped from 100% back to 0% while the files
    // were written to the destination folder.
    final atDownloadEnd = receiveBarProgress(downloaded: 1);

    expect(atDownloadEnd, closeTo(0.9, 1e-9));
    expect(receiveBarProgress(exported: 0), atDownloadEnd);
    expect(receiveBarProgress(exported: 0.5), greaterThan(atDownloadEnd));
    expect(receiveBarProgress(exported: 1), closeTo(1.0, 1e-9));
  });

  test('the receive bar only ever advances and stops at full', () {
    var previous = 0.0;
    for (final step in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final value = receiveBarProgress(downloaded: step);
      expect(value, greaterThanOrEqualTo(previous));
      previous = value;
    }
    for (final step in [0.0, 0.25, 0.5, 1.0]) {
      final value = receiveBarProgress(exported: step);
      expect(value, greaterThanOrEqualTo(previous));
      previous = value;
    }

    expect(receiveBarProgress(downloaded: 1.4), closeTo(0.9, 1e-9));
    expect(receiveBarProgress(exported: 2), closeTo(1.0, 1e-9));
  });
}
