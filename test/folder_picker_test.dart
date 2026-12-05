import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sendme/src/models/transfer_item.dart';
import 'package:sendme/src/services/storage_service.dart';
import 'package:sendme/src/state/history_controller.dart';
import 'package:sendme/src/state/transfer_controller.dart';
import 'package:sendme/src/widgets/folder_picker_modal.dart';

TransferItem _item({
  required String ticket,
  required bool isSend,
  required int seconds,
  String status = 'Completed',
}) =>
    TransferItem(
      isSend: isSend,
      path: '/tmp/$ticket',
      ticket: ticket,
      status: status,
      size: BigInt.from(1024),
      timestamp: DateTime.utc(2026, 1, 1).add(Duration(seconds: seconds)),
      files: const [],
    );

void main() {
  testWidgets(
    'folder picker builds before initialization and can close early',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync('sendme-picker-');
      addTearDown(() => directory.deleteSync(recursive: true));

      await tester.pumpWidget(
        MaterialApp(home: FolderPickerModal(initialPath: directory.path)),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  test('a failed history read is merged before the next save', () async {
    final stored = [_item(ticket: 'old-share', isSend: true, seconds: 0)];
    var reads = 0;
    List<TransferItem>? saved;
    final history = HistoryController(
      loadHistory: () async {
        reads++;
        if (reads == 1) throw const FileSystemException('unreadable history');
        return stored;
      },
      saveHistory: (items) async => saved = items,
    );
    addTearDown(history.dispose);

    await history.load();
    expect(reads, 1);
    expect(history.history, isEmpty);

    await history.addEntry(_item(ticket: 'new-share', isSend: true, seconds: 30));
    await pumpEventQueue();

    expect(saved, isNotNull);
    expect(saved!.map((item) => item.ticket), ['new-share', 'old-share']);
    expect(history.history.map((item) => item.ticket), [
      'new-share',
      'old-share',
    ]);
  });

  test('clear discards stored rows after a failed read', () async {
    List<TransferItem>? saved;
    final history = HistoryController(
      loadHistory: () async => throw const FileSystemException('unreadable'),
      saveHistory: (items) async => saved = items,
    );
    addTearDown(history.dispose);

    await history.load();
    await history.addEntry(_item(ticket: 'new-share', isSend: true, seconds: 30));
    await pumpEventQueue();
    expect(saved, isNull);

    await history.clear();
    await pumpEventQueue();
    expect(saved, isEmpty);
    expect(history.history, isEmpty);
  });

  test('markStopped only changes sent rows', () async {
    final history = HistoryController(
      loadHistory: () async => [
        _item(ticket: 'shared-ticket', isSend: false, seconds: 0),
      ],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    await history.load();

    history.markStopped('shared-ticket');
    expect(history.history.single.status, 'Completed');

    final sends = HistoryController(
      loadHistory: () async => [
        _item(ticket: 'shared-ticket', isSend: true, seconds: 0),
      ],
      saveHistory: (items) async {},
    );
    addTearDown(sends.dispose);
    await sends.load();

    sends.markStopped('shared-ticket');
    expect(sends.history.single.status, 'Stopped');
  });

  test('history exposes one cached read-only snapshot', () async {
    final history = HistoryController(
      loadHistory: () async => [_item(ticket: 'a', isSend: true, seconds: 0)],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    await history.load();

    expect(identical(history.history, history.history), isTrue);
    expect(
      () => history.history.add(_item(ticket: 'b', isSend: true, seconds: 5)),
      throwsUnsupportedError,
    );
  });

  test('receiving uses the default destination folder', () async {
    final history = HistoryController(
      loadHistory: () async => const [],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    final transfer = TransferController(
      history: history,
      resolveDefaultDestination: () async => '/tmp/Download/Sendme',
    );
    addTearDown(transfer.dispose);

    await transfer.initializeDestination();
    expect(transfer.destController.text, '/tmp/Download/Sendme');
  });

  test('a folder picked during initialization is not replaced', () async {
    final history = HistoryController(
      loadHistory: () async => const [],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    final resolved = Completer<String?>();
    final transfer = TransferController(
      history: history,
      resolveDefaultDestination: () => resolved.future,
    );
    addTearDown(transfer.dispose);

    final initialization = transfer.initializeDestination();
    transfer.destController.text = '/tmp/picked-by-user';
    resolved.complete('/tmp/Download/Sendme');
    await initialization;

    expect(transfer.destController.text, '/tmp/picked-by-user');
  });

  test('receiving without a destination asks the user to pick one', () async {
    final history = HistoryController(
      loadHistory: () async => const [],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    final transfer = TransferController(
      history: history,
      resolveDefaultDestination: () async => null,
    );
    addTearDown(transfer.dispose);
    var prompted = 0;
    transfer.onDestinationRequired = () => prompted++;
    transfer.ticketController.text = 'sendme-valid-ticket';

    await transfer.startDownloading();

    expect(prompted, 1);
    expect(transfer.receiveError, isNotNull);
    expect(transfer.isReceiving, isFalse);
  });

  test('the default destination is resolved once for startup and download', () async {
    final history = HistoryController(
      loadHistory: () async => const [],
      saveHistory: (items) async {},
    );
    addTearDown(history.dispose);
    var lookups = 0;
    final transfer = TransferController(
      history: history,
      resolveDefaultDestination: () async {
        lookups++;
        return '/tmp/Download/Sendme';
      },
    );
    addTearDown(transfer.dispose);

    await Future.wait([
      transfer.initializeDestination(),
      transfer.startDownloading(),
    ]);

    expect(lookups, 1);
    expect(transfer.destController.text, '/tmp/Download/Sendme');
  });

  test('clear during a recovery read does not restore old rows', () async {
    final stored = [_item(ticket: 'old-share', isSend: true, seconds: 0)];
    final gate = Completer<List<TransferItem>>();
    var reads = 0;
    List<TransferItem>? saved;
    final history = HistoryController(
      loadHistory: () {
        reads++;
        return reads == 1
            ? Future<List<TransferItem>>.error(
                const FileSystemException('unreadable'),
              )
            : gate.future;
      },
      saveHistory: (items) async => saved = items,
    );
    addTearDown(history.dispose);

    await history.load();
    expect(history.history, isEmpty);

    final added =
        history.addEntry(_item(ticket: 'new-share', isSend: true, seconds: 30));
    await pumpEventQueue();
    await history.clear();
    gate.complete(stored);
    await added;
    await pumpEventQueue();

    expect(history.history.map((item) => item.ticket), ['new-share']);
    expect(saved!.map((item) => item.ticket), ['new-share']);
  });

  test('the writability probe never touches existing files', () async {
    final directory = Directory.systemTemp.createTempSync('sendme-probe-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final existing = File('${directory.path}/.sendme_probe')
      ..writeAsStringSync('keep me');
    Directory('${directory.path}/sub').createSync();

    expect(await StorageService.isWritableFolder(directory.path), isTrue);

    expect(existing.existsSync(), isTrue);
    expect(existing.readAsStringSync(), 'keep me');
    expect(Directory('${directory.path}/sub').existsSync(), isTrue);
    expect(
      directory.listSync().map((entry) => entry.path.split('/').last).toSet(),
      {'.sendme_probe', 'sub'},
    );
  });
}
