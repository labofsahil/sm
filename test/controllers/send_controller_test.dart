import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/src/controllers/send_controller.dart';
import 'package:my_app/src/models/transfer_item.dart';
import 'package:my_app/src/rust/api/sendme.dart';
import 'package:my_app/src/services/storage_service.dart';

import 'fake_sendme_bridge.dart';

void main() {
  late FakeSendmeBridge bridge;
  late List<TransferItem> shares;
  late List<String> stoppedTickets;
  late SendController controller;

  setUp(() {
    bridge = FakeSendmeBridge();
    shares = <TransferItem>[];
    stoppedTickets = <String>[];
    controller = SendController(
      bridge: bridge,
      tempDirectory: () async => '/tmp',
      onShareStarted: (item) async => shares.add(item),
      onShareStopped: (ticket) async => stoppedTickets.add(ticket),
    );
  });

  tearDown(() async {
    controller.dispose();
    await bridge.close();
  });

  test('refuses to share without a selection', () async {
    await controller.start();

    expect(controller.error, contains('Select a file or folder'));
    expect(bridge.startSendCalls, 0);
  });

  test('refuses to share the filesystem root', () async {
    controller.select('/');

    await controller.start();

    expect(controller.error, isNotNull);
    expect(bridge.startSendCalls, 0);
  });

  test('imports then publishes the ticket and records the share', () async {
    controller.select('/data/report.pdf');

    await controller.start();
    bridge.sendEvents.add(
      SendProgress.importing(
        fileName: 'report.pdf',
        bytesDone: BigInt.from(50),
        bytesTotal: BigInt.from(100),
      ),
    );
    await pumpEventQueue();
    expect(controller.isImporting, isTrue);
    expect(controller.progress, 0.5);

    bridge.sendEvents.add(SendProgress.importDone(totalSize: BigInt.from(100)));
    bridge.sendEvents.add(SendProgress.sharing(ticket: 'ticket-1'));
    await pumpEventQueue();

    expect(controller.isSending, isTrue);
    expect(controller.isImporting, isFalse);
    expect(controller.ticket, 'ticket-1');
    expect(controller.status, 'Active & Available');
    expect(controller.progress, 1.0);
    expect(shares.single.ticket, 'ticket-1');
    expect(shares.single.isSend, isTrue);
    expect(shares.single.size, BigInt.from(100));
  });

  test('surfaces a send failure from the stream', () async {
    controller.select('/data/report.pdf');

    await controller.start();
    bridge.sendEvents.add(SendProgress.failed(error: 'disk full'));
    await pumpEventQueue();

    expect(controller.isSending, isFalse);
    expect(controller.error, 'disk full');
    expect(controller.status, 'Failed: disk full');
  });

  test('stop clears the session and reports it', () async {
    controller.select('/data/report.pdf');
    await controller.start();
    bridge.sendEvents.add(SendProgress.sharing(ticket: 'ticket-1'));
    await pumpEventQueue();

    await controller.stop();

    expect(bridge.stopSendCalls, 1);
    expect(controller.isSending, isFalse);
    expect(controller.ticket, isNull);
    expect(controller.status, isEmpty);
    expect(stoppedTickets, ['ticket-1']);
  });

  test('selecting a folder keeps its stats and clears errors', () async {
    controller.reportError('picker blew up');

    controller.select(
      '/data/photos',
      stats: const FolderStats(fileCount: 3, totalBytes: 3000),
    );

    expect(controller.error, isNull);
    expect(controller.folderStats!.fileCount, 3);

    controller.clearSelection();
    expect(controller.path, isNull);
    expect(controller.folderStats, isNull);
  });

  test('ignores another start while the import is still running', () async {
    controller.select('/data/report.pdf');

    await controller.start();
    await controller.start();

    expect(bridge.startSendCalls, 1);

    bridge.sendEvents.add(SendProgress.sharing(ticket: 'ticket-1'));
    await pumpEventQueue();

    expect(controller.ticket, 'ticket-1');
    expect(bridge.startSendCalls, 1);
  });

  test('stop during preparation releases the busy guard', () async {
    controller.select('/data/report.pdf');
    await controller.start();

    await controller.stop();
    await controller.start();

    expect(bridge.startSendCalls, 2);
  });

  test('marks a share stopped only after its history entry exists', () async {
    final entryWritten = Completer<void>();
    final order = <String>[];
    final slow = SendController(
      bridge: bridge,
      tempDirectory: () async => '/tmp',
      onShareStarted: (item) async {
        order.add('history-add');
        await entryWritten.future;
        order.add('history-added');
      },
      onShareStopped: (ticket) async => order.add('stopped:$ticket'),
    );
    addTearDown(slow.dispose);

    slow.select('/data/report.pdf');
    await slow.start();
    bridge.sendEvents.add(SendProgress.sharing(ticket: 'ticket-9'));
    await pumpEventQueue();

    final stopping = slow.stop();
    await pumpEventQueue();
    expect(order, ['history-add']);

    entryWritten.complete();
    await stopping;

    expect(order, ['history-add', 'history-added', 'stopped:ticket-9']);
  });

  test('overlapping stops reset the session once', () async {
    controller.select('/data/report.pdf');
    await controller.start();
    bridge.sendEvents.add(SendProgress.sharing(ticket: 'ticket-1'));
    await pumpEventQueue();

    var notifications = 0;
    controller.addListener(() => notifications++);

    await Future.wait([controller.stop(), controller.stop()]);

    expect(notifications, 1);
    expect(controller.isSending, isFalse);
    expect(controller.ticket, isNull);
  });
}
