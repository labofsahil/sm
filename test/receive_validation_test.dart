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
}
