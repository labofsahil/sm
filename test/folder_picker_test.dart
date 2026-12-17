import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sendme/src/services/storage_service.dart';
import 'package:sendme/src/state/transfer_controller.dart';
import 'package:sendme/src/widgets/folder_picker_modal.dart';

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

  test('receiving uses the default destination folder', () async {
    final transfer = TransferController(
      resolveDefaultDestination: () async => '/tmp/Download/Sendme',
    );
    addTearDown(transfer.dispose);

    await transfer.initializeDestination();
    expect(transfer.destController.text, '/tmp/Download/Sendme');
  });

  test('a folder picked during initialization is not replaced', () async {
    final resolved = Completer<String?>();
    final transfer = TransferController(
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
    final transfer = TransferController(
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

  test(
    'the default destination is resolved once for startup and download',
    () async {
      var lookups = 0;
      final transfer = TransferController(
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
    },
  );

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

  testWidgets('folder picker given a file path opens its parent directory', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('sendme-parent-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/photo.jpg')..writeAsStringSync('data');

    await tester.pumpWidget(
      MaterialApp(home: FolderPickerModal(initialPath: file.path)),
    );
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
        if (find.text('photo.jpg').evaluate().isNotEmpty) break;
      }
    });
    await tester.pump();

    expect(find.text(directory.path), findsOneWidget);
    expect(find.text('photo.jpg'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
