import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sendme/src/services/storage_service.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/views/tabs/send_tab.dart';

Widget _tab({String? sendPath, FolderStats? stats, String? error}) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    home: Scaffold(
      body: SendTab(
        sendPath: sendPath,
        folderStats: stats,
        isImporting: false,
        isSending: false,
        sendTicket: null,
        sendStatus: '',
        sendProgress: 0,
        sendError: error,
        onPickFile: () {},
        onPickFolder: () {},
        onClearSelection: () {},
        onStartSharing: () {},
        onStopSharing: () {},
        onCopyTicket: (_) {},
        onShareTicket: (_) {},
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
  await tester.runAsync(GoogleFonts.pendingFonts);
  await tester.pump();
}

void main() {
  testWidgets('the empty share screen fits a 360 px phone', (tester) async {
    final semantics = tester.ensureSemantics();

    await _pumpTab(tester, _tab());

    expect(tester.takeException(), isNull);
    expect(find.text('Select what you want to share'), findsOneWidget);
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
    expect(find.textContaining('3 files'), findsOneWidget);
    expect(find.text('Generate Share Link'), findsOneWidget);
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
}
