import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/rust/api/sendme.dart';
import 'package:sendme/src/services/storage_service.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/tabs/send_tab.dart';

import 'support/test_fonts.dart';

Widget _tab({
  String? sendPath,
  int? fileSizeBytes,
  FolderStats? stats,
  String? error,
  bool isSending = false,
  String? ticket,
  double progress = 0,
  void Function(String)? onCopy,
  VoidCallback? onPickFile,
  VoidCallback? onPickFolder,
  VoidCallback? onRetryFileSize,
  SendPeerState peerState = SendPeerState.waiting,
  String? status,
}) {
  return MaterialApp(
    theme: AppTheme.light,
    builder: (context, child) => AppShell(child: child ?? const SizedBox()),
    home: Scaffold(
      body: SendTab(
        sendPath: sendPath,
        fileSizeBytes: fileSizeBytes,
        folderStats: stats,
        isImporting: false,
        isSending: isSending,
        sendTicket: ticket,
        sendStatus: status ?? (isSending ? 'Waiting for the other phone' : ''),
        sendProgress: progress,
        sendError: error,
        peerState: peerState,
        onPickFile: onPickFile ?? () {},
        onPickFolder: onPickFolder ?? () {},
        onClearSelection: () {},
        onStartSharing: () {},
        onStopSharing: () {},
        onCopyTicket: onCopy ?? (_) {},
        onShareTicket: (_) {},
        onRetryFileSize: onRetryFileSize,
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

void main() {
  setUpAll(loadBundledFonts);

  testWidgets('the empty share screen fits a 360 px phone', (tester) async {
    final semantics = tester.ensureSemantics();

    await _pumpTab(tester, _tab());

    expect(tester.takeException(), isNull);
    expect(find.text('Pick the file, then show the code.'), findsOneWidget);
    expect(find.text('Choose a file'), findsOneWidget);
    expect(find.text('Pick a folder'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Choose a file or folder to share')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a picked folder shows its file count and size', (tester) async {
    await _pumpTab(
      tester,
      _tab(
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 3, totalBytes: 2048),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('3 files · 2.00 KB'), findsOneWidget);
    expect(find.text('Show code'), findsOneWidget);
  });

  testWidgets('the long folder name does not overflow the card', (
    tester,
  ) async {
    await _pumpTab(
      tester,
      _tab(
        sendPath:
            '/storage/emulated/0/Download/a-rather-long-folder-name-that-keeps-going-and-going',
        stats: const FolderStats(fileCount: 1, totalBytes: 10),
      ),
    );

    expect(tester.takeException(), isNull);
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
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 3, totalBytes: 2048),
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
          sendPath: '/storage/emulated/0/Download/Photos',
          stats: const FolderStats(fileCount: 3, totalBytes: 2048),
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
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 3, totalBytes: 2048),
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
      _tab(
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 3, totalBytes: 2048),
        isSending: true,
        onCopy: copied.add,
      ),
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

  testWidgets('change action routes to folder or file picker matching type', (
    tester,
  ) async {
    var filePicks = 0;
    var folderPicks = 0;

    await _pumpTab(
      tester,
      _tab(
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 2, totalBytes: 512),
        onPickFile: () => filePicks++,
        onPickFolder: () => folderPicks++,
      ),
    );
    await tester.tap(find.text('Change'));
    await tester.pump();
    expect(folderPicks, 1);
    expect(filePicks, 0);

    await _pumpTab(
      tester,
      _tab(
        sendPath: '/nonexistent/archive.zip',
        fileSizeBytes: 2048,
        onPickFile: () => filePicks++,
        onPickFolder: () => folderPicks++,
      ),
    );
    expect(find.text('2.00 KB'), findsOneWidget);
    await tester.tap(find.text('Change'));
    await tester.pump();
    expect(filePicks, 1);
    expect(folderPicks, 1);
  });

  testWidgets('active folder share displays a folder icon', (tester) async {
    await _pumpTab(
      tester,
      _tab(
        sendPath: '/storage/emulated/0/Download/Photos',
        stats: const FolderStats(fileCount: 2, totalBytes: 512),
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
          sendPath: '/tmp/temporarily-unreadable.bin',
          onRetryFileSize: () => retries++,
        ),
      );
      expect(find.text('File'), findsOneWidget);
      expect(retries, 1);

      await _pumpTab(
        tester,
        _tab(
          sendPath: '/tmp/temporarily-unreadable.bin',
          onRetryFileSize: () => retries++,
        ),
      );
      expect(retries, 2);

      await _pumpTab(
        tester,
        _tab(
          sendPath: '/tmp/temporarily-unreadable.bin',
          fileSizeBytes: 4096,
          onRetryFileSize: () => retries++,
        ),
      );
      expect(find.text('4.00 KB'), findsOneWidget);
      expect(retries, 2);
    },
  );
}
