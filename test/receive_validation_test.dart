import 'dart:async';
import 'dart:io';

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

  test('formatTransferSpeed formats B/s, KB/s, and MB/s cleanly', () {
    expect(formatTransferSpeed(0), '0 B/s');
    expect(formatTransferSpeed(-5), '0 B/s');
    expect(formatTransferSpeed(double.nan), '0 B/s');
    expect(formatTransferSpeed(512), '512 B/s');
    expect(formatTransferSpeed(256 * 1024), '256 KB/s');
    expect(formatTransferSpeed(2.5 * 1024 * 1024), '2.5 MB/s');
  });

  test(
    'concurrent startDownloading calls while resolving destination are coalesced',
    () async {
      final completer = Completer<String?>();
      var prompted = 0;
      final transfer = TransferController(
        resolveDefaultDestination: () => completer.future,
      )..onDestinationRequired = () => prompted++;
      addTearDown(transfer.dispose);

      transfer.ticketController.text = 'blobabc';
      final first = transfer.startDownloading();
      final second = transfer.startDownloading();
      completer.complete(null);
      await Future.wait([first, second]);

      expect(prompted, 1);
      expect(transfer.isReceiving, isFalse);
    },
  );

  test(
    'addSendFiles deduplicates paths, resolves sizes asynchronously, and removes items cleanly',
    () async {
      final dir = Directory.systemTemp.createTempSync('sendme-size-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final first = File('${dir.path}/sample.bin')
        ..writeAsBytesSync(List.filled(1234, 1));
      final second = File('${dir.path}/notes.txt')
        ..writeAsBytesSync(List.filled(56, 2));

      final transfer = _controller();
      addTearDown(transfer.dispose);

      transfer.addSendFiles([first.path, first.path, second.path]);
      expect(transfer.sendItems.length, 2);

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (transfer.sendItems.any((item) => item.sizeBytes == null) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(transfer.sendItems[0].sizeBytes, 1234);
      expect(transfer.sendItems[1].sizeBytes, 56);

      transfer.removeSendItem(first.path);
      expect(transfer.sendItems.map((i) => i.path), [second.path]);

      transfer.clearSendSelection();
      expect(transfer.sendItems, isEmpty);
    },
  );

  test(
    'retrySendFileSizes recovers file size after a failed lookup without reselection',
    () async {
      final dir = Directory.systemTemp.createTempSync('sendme-retry-size-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/later.bin');

      final transfer = _controller();
      addTearDown(transfer.dispose);

      var notifications = 0;
      transfer.addListener(() => notifications++);

      transfer.addSendFiles([file.path]);
      expect(notifications, 1);

      // Let the initial lookup fail against the missing file; failure must not
      // trigger a rebuild notification loop.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(transfer.sendItems.single.sizeBytes, isNull);
      expect(notifications, 1);

      // Once the file becomes readable, retrying recovers its size without
      // reselecting, and duplicate calls while in flight do not double-notify.
      file.writeAsBytesSync(List.filled(4321, 7));
      transfer.retrySendFileSizes();
      transfer.retrySendFileSizes();

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (transfer.sendItems.single.sizeBytes == null &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(transfer.sendItems.single.sizeBytes, 4321);
      expect(notifications, 2);
    },
  );

  test('startSharing rejects an empty selection with clear feedback', () async {
    final transfer = _controller();
    addTearDown(transfer.dispose);

    await transfer.startSharing();

    expect(transfer.isSending, isFalse);
    expect(transfer.sendError, contains('at least one'));
  });
}
