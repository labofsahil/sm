import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/src/controllers/receive_controller.dart';
import 'package:my_app/src/models/transfer_item.dart';
import 'package:my_app/src/rust/api/sendme.dart';
import 'package:my_app/src/services/storage_service.dart';

import 'fake_sendme_bridge.dart';

void main() {
  late FakeSendmeBridge bridge;
  late List<TransferItem> completed;
  late List<List<String>> exported;
  late bool writable;
  late DateTime now;
  late ReceiveController controller;

  setUp(() {
    bridge = FakeSendmeBridge();
    completed = <TransferItem>[];
    exported = <List<String>>[];
    writable = true;
    now = DateTime(2026, 1, 1, 12);
    controller = ReceiveController(
      bridge: bridge,
      tempDirectory: () async => '/tmp',
      isWritable: (_) async => writable,
      onTransferCompleted: (item) async => completed.add(item),
      onFilesExported: exported.add,
      now: () => now,
    );
  });

  tearDown(() async {
    controller.dispose();
    await bridge.close();
  });

  test('ignores an empty ticket or destination', () async {
    await controller.start(ticket: '  ', destination: '/data/in');
    await controller.start(ticket: 'ticket-1', destination: '');

    expect(bridge.startReceiveCalls, 0);
    expect(controller.isReceiving, isFalse);
  });

  test('refuses root and system destinations', () async {
    await controller.start(ticket: 'ticket-1', destination: '/');

    expect(controller.error, contains('root or system'));
    expect(bridge.startReceiveCalls, 0);
  });

  test('reports an unwritable destination instead of starting', () async {
    writable = false;

    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    expect(bridge.startReceiveCalls, 0);
    expect(controller.isReceiving, isFalse);
    expect(controller.error, contains('Cannot write to /data/in'));
  });

  test('tracks download progress from the stream', () async {
    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    bridge.receiveEvents.add(ReceiveProgress.connecting());
    bridge.receiveEvents.add(
      ReceiveProgress.downloading(
        bytesDownloaded: BigInt.from(512 * 1024),
        totalBytes: BigInt.from(1024 * 1024),
        percentage: 50,
      ),
    );
    await pumpEventQueue();

    expect(controller.isReceiving, isTrue);
    expect(controller.progress, 0.5);
    expect(controller.status, 'Downloading: 512.00 KB / 1.00 MB');
  });

  test('reports a transfer rate once enough time passed', () async {
    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    now = now.add(const Duration(seconds: 1));
    bridge.receiveEvents.add(
      ReceiveProgress.downloading(
        bytesDownloaded: BigInt.from(2 * 1024 * 1024),
        totalBytes: BigInt.from(4 * 1024 * 1024),
        percentage: 50,
      ),
    );
    await pumpEventQueue();

    expect(controller.speed, '2.0 MB/s');
  });

  test('records a finished transfer with its exported files', () async {
    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    bridge.receiveEvents.add(
      ReceiveProgress.finished(
        totalFiles: BigInt.one,
        totalBytes: BigInt.from(10),
        exportedPaths: const ['/data/in/a.txt'],
      ),
    );
    await pumpEventQueue();

    expect(controller.isReceiving, isFalse);
    expect(controller.progress, 1.0);
    expect(controller.status, 'Success! Saved to /data/in');
    expect(exported.single, ['/data/in/a.txt']);
    expect(completed.single.isSend, isFalse);
    expect(completed.single.files, ['/data/in/a.txt']);
    expect(completed.single.ticket, 'ticket-1');
  });

  test('cancel aborts on the Rust side and resets the card', () async {
    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    await controller.cancel();

    expect(bridge.cancelReceiveCalls, 1);
    expect(controller.isReceiving, isFalse);
    expect(controller.status, 'Cancelled');
    expect(controller.progress, 0.0);
  });

  test('a stream failure lands in the error card', () async {
    await controller.start(ticket: 'ticket-1', destination: '/data/in');

    bridge.receiveEvents.add(ReceiveProgress.failed(error: 'remote gone'));
    await pumpEventQueue();

    expect(controller.isReceiving, isFalse);
    expect(controller.error, 'remote gone');
    expect(controller.status, 'Failed: remote gone');
  });

  test('formats rates in MB/s and KB/s', () {
    expect(ReceiveController.formatSpeed(2 * 1024 * 1024), '2.0 MB/s');
    expect(ReceiveController.formatSpeed(2048), '2 KB/s');
    expect(ReceiveController.formatSpeed(0), '0 KB/s');
  });

  test('refuses /sys and /proc and everything inside them', () async {
    for (final destination in ['/sys', '/sys/', '/proc', '/proc/self/fd']) {
      await controller.start(ticket: 'ticket-1', destination: destination);

      expect(controller.error, contains('root or system'), reason: destination);
    }

    expect(bridge.startReceiveCalls, 0);
  });

  test('allows folders that only share the /sys or /proc prefix', () async {
    await controller.start(ticket: 'ticket-1', destination: '/sys-backups');
    expect(controller.error, isNull);
    expect(bridge.lastDestination, '/sys-backups');

    await controller.cancel();
    await controller.start(
      ticket: 'ticket-2',
      destination: '/procurement/incoming',
    );

    expect(controller.error, isNull);
    expect(bridge.lastDestination, '/procurement/incoming');
    expect(controller.isReceiving, isTrue);
  });

  group('StorageService.isDirectoryWritable', () {
    late Directory destination;

    setUp(() {
      destination = Directory.systemTemp.createTempSync('sendme-probe-');
    });

    tearDown(() {
      if (destination.existsSync()) destination.deleteSync(recursive: true);
    });

    test('leaves existing destination files untouched', () async {
      final existing = File('${destination.path}/.sendme_write_probe')
        ..writeAsStringSync('keep me');

      expect(
        await StorageService.isDirectoryWritable(destination.path),
        isTrue,
      );

      expect(existing.existsSync(), isTrue);
      expect(existing.readAsStringSync(), 'keep me');
      expect(
        destination.listSync().map((entity) => entity.path.split('/').last),
        ['.sendme_write_probe'],
      );
    });

    test('reports a missing parent it cannot create', () async {
      final blocked = File('${destination.path}/file')
        ..writeAsStringSync('not a directory');

      expect(
        await StorageService.isDirectoryWritable('${blocked.path}/nested'),
        isFalse,
      );
    });
  });
}
