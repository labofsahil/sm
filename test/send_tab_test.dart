import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/rust/api/sendme.dart';
import 'package:sendme/src/state/transfer_controller.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/tabs/send_tab.dart';

import 'support/test_fonts.dart';

Widget _tab({
  List<SendSelectionItem> items = const [],
  String? error,
  bool isSending = false,
  String? ticket,
  double progress = 0,
  void Function(String)? onCopy,
  VoidCallback? onPickFiles,
  VoidCallback? onPickFolder,
  void Function(String)? onRemoveItem,
  VoidCallback? onClearSelection,
  VoidCallback? onRetryFileSizes,
  SendPeerState peerState = SendPeerState.waiting,
  String? status,
}) {
  return MaterialApp(
    theme: AppTheme.light,
    builder: (context, child) => AppShell(child: child ?? const SizedBox()),
    home: Scaffold(
      body: SendTab(
        sendItems: items,
        isImporting: false,
        isSending: isSending,
        sendTicket: ticket,
        sendStatus: status ?? (isSending ? 'Waiting for the other phone' : ''),
        sendProgress: progress,
        sendError: error,
        peerState: peerState,
        onPickFiles: onPickFiles ?? () {},
        onPickFolder: onPickFolder ?? () {},
        onRemoveItem: onRemoveItem ?? (_) {},
        onClearSelection: onClearSelection ?? () {},
        onStartSharing: () {},
        onStopSharing: () {},
        onCopyTicket: onCopy ?? (_) {},
        onShareTicket: (_) {},
        onRetryFileSizes: onRetryFileSizes,
      ),
    ),
  );
}

Future<void> _pumpTab(WidgetTester tester, Widget tab) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(tab);
  await tester.pump();
}

const _photosFolder = SendSelectionItem(
  path: '/storage/emulated/0/Download/Photos',
  name: 'Photos',
  isFolder: true,
  sizeBytes: 2048,
  fileCount: 3,
);

void main() {
  setUpAll(loadBundledFonts);

  testWidgets('the empty share screen fits a 360 px phone', (tester) async {
    final semantics = tester.ensureSemantics();

    await _pumpTab(tester, _tab());

    expect(tester.takeException(), isNull);
    expect(find.text('Pick files, then show the code.'), findsOneWidget);
    expect(find.text('Choose files'), findsOneWidget);
    expect(find.text('Pick a folder'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Choose files or a folder to share')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a picked folder shows its file count and size', (tester) async {
    await _pumpTab(tester, _tab(items: const [_photosFolder]));

    expect(tester.takeException(), isNull);
    expect(find.text('3 files · 2.00 KB'), findsOneWidget);
    expect(find.text('Show code'), findsOneWidget);
  });

  testWidgets('multiple selected files and folders show summary and remove', (
    tester,
  ) async {
    final removed = <String>[];
    const fileA = SendSelectionItem(
      path: '/tmp/report.pdf',
      name: 'report.pdf',
      isFolder: false,
      sizeBytes: 1024,
    );
    const fileB = SendSelectionItem(
      path: '/tmp/notes.txt',
      name: 'notes.txt',
      isFolder: false,
      sizeBytes: 512,
    );

    await _pumpTab(
      tester,
      _tab(
        items: const [fileA, fileB, _photosFolder],
        onRemoveItem: removed.add,
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('3 items selected'), findsOneWidget);
    expect(find.text('5 files · 3.50 KB'), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Clear all'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove notes.txt'));
    await tester.pump();
    expect(removed, ['/tmp/notes.txt']);
  });

  testWidgets('the long folder name does not overflow the card', (
    tester,
  ) async {
    await _pumpTab(
      tester,
      _tab(
        items: const [
          SendSelectionItem(
            path:
                '/storage/emulated/0/Download/a-rather-long-folder-name-that-keeps-going-and-going',
            name: 'a-rather-long-folder-name-that-keeps-going-and-going',
            isFolder: true,
            sizeBytes: 10,
            fileCount: 1,
          ),
        ],
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('1 file · 10 B'), findsOneWidget);
  });

  testWidgets('a picker error is stated in words next to a retry hint', (
    tester,
  ) async {
    await _pumpTab(
      tester,
      _tab(error: 'Could not read that folder: permission denied'),
    );

    expect(find.textContaining('permission denied'), findsOneWidget);
    expect(find.textContaining('try again'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sharing shows the code plate and copies the code', (
    tester,
  ) async {
    final copied = <String>[];
    await _pumpTab(
      tester,
      _tab(
        items: const [_photosFolder],
        isSending: true,
        ticket: 'blob1qd4x9sharecode',
        progress: 0.42,
        onCopy: copied.add,
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Show this code to the other phone.'), findsOneWidget);
    expect(find.text('SHARE CODE'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('Stop sharing'), findsOneWidget);

    await tester.tap(find.text('Copy code'));
    await tester.pump();
    expect(copied, ['blob1qd4x9sharecode']);
  });

  testWidgets('the plate marker follows the live peer state', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final (state, label) in [
      (SendPeerState.waiting, 'Waiting'),
      (SendPeerState.connected, 'Sending'),
      (SendPeerState.finished, 'Ended'),
    ]) {
      await _pumpTab(
        tester,
        _tab(
          items: const [_photosFolder],
          isSending: true,
          ticket: 'blob1qd4x9sharecode',
          progress: 1,
          peerState: state,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text(label), findsOneWidget, reason: '$state');
      expect(
        find.bySemanticsLabel(RegExp('Share status: $label')),
        findsOneWidget,
        reason: '$state',
      );
    }
    semantics.dispose();
  });

  testWidgets('the ready share does not claim a percentage', (tester) async {
    await _pumpTab(
      tester,
      _tab(
        items: const [_photosFolder],
        isSending: true,
        ticket: 'blob1qd4x9sharecode',
        progress: 1,
        status: 'Sending to the other phone…',
      ),
    );

    expect(find.text('Sending to the other phone…'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('share actions stay disabled until a ticket exists', (
    tester,
  ) async {
    final copied = <String>[];
    final semantics = tester.ensureSemantics();

    await _pumpTab(
      tester,
      _tab(items: const [_photosFolder], isSending: true, onCopy: copied.add),
    );

    expect(find.text('Waiting for the share code…'), findsOneWidget);
    for (final label in ['Copy code', 'Share code', 'Show QR code']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
        reason: label,
      );
    }

    await tester.tap(find.text('Copy code'), warnIfMissed: false);
    await tester.pump();
    expect(copied, isEmpty);
    expect(find.text('Stop sharing'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('add actions invoke file and folder pickers', (tester) async {
    var filePicks = 0;
    var folderPicks = 0;

    await _pumpTab(
      tester,
      _tab(
        items: const [_photosFolder],
        onPickFiles: () => filePicks++,
        onPickFolder: () => folderPicks++,
      ),
    );
    await tester.tap(find.text('Add files'));
    await tester.pump();
    await tester.tap(find.text('Add folder'));
    await tester.pump();
    expect(filePicks, 1);
    expect(folderPicks, 1);
  });

  testWidgets('active folder share displays a folder icon', (tester) async {
    await _pumpTab(
      tester,
      _tab(
        items: const [_photosFolder],
        isSending: true,
        ticket: 'blob1qd4x9sharecode',
        progress: 1,
      ),
    );

    expect(find.byIcon(FLucideIcons.folder), findsOneWidget);
  });

  testWidgets(
    'rebuilding with a missing file size retries the lookup asynchronously',
    (tester) async {
      var retries = 0;

      await _pumpTab(
        tester,
        _tab(
          items: const [
            SendSelectionItem(
              path: '/tmp/temporarily-unreadable.bin',
              name: 'temporarily-unreadable.bin',
              isFolder: false,
            ),
          ],
          onRetryFileSizes: () => retries++,
        ),
      );
      expect(find.text('File'), findsOneWidget);
      expect(retries, 1);

      await _pumpTab(
        tester,
        _tab(
          items: const [
            SendSelectionItem(
              path: '/tmp/temporarily-unreadable.bin',
              name: 'temporarily-unreadable.bin',
              isFolder: false,
            ),
          ],
          onRetryFileSizes: () => retries++,
        ),
      );
      expect(retries, 2);

      await _pumpTab(
        tester,
        _tab(
          items: const [
            SendSelectionItem(
              path: '/tmp/temporarily-unreadable.bin',
              name: 'temporarily-unreadable.bin',
              isFolder: false,
              sizeBytes: 4096,
            ),
          ],
          onRetryFileSizes: () => retries++,
        ),
      );
      expect(find.text('4.00 KB'), findsOneWidget);
      expect(retries, 2);
    },
  );
}
