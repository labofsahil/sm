import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/tabs/receive_tab.dart';

import 'support/test_fonts.dart';

Widget _tab({
  required TextEditingController ticket,
  String? error,
  VoidCallback? onStart,
  bool isReceiving = false,
  bool receiveComplete = false,
  BigInt? receivedFiles,
  String receivedDestination = '',
  VoidCallback? onReceiveAnother,
}) {
  return MaterialApp(
    theme: AppTheme.light,
    builder: (context, child) => AppShell(child: child ?? const SizedBox()),
    home: Scaffold(
      body: ReceiveTab(
        ticketController: ticket,
        destController: TextEditingController(text: '/tmp'),
        isReceiving: isReceiving,
        receiveStatus: isReceiving ? 'Downloading files' : '',
        receiveProgress: isReceiving ? 0.35 : 0,
        receiveSpeed: isReceiving ? '1.2 MB/s' : null,
        elapsedTime: isReceiving ? '4s' : null,
        receiveError: error,
        receiveComplete: receiveComplete,
        receivedFiles: receivedFiles,
        receivedDestination: receivedDestination,
        onReceiveAnother: onReceiveAnother,
        onPickDestFolder: () {},
        onShowStorageInfo: () {},
        onStartDownloading: onStart ?? () {},
        onCancelDownloading: () {},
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

  testWidgets('the receive form fits a 360 px phone', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(tester, _tab(ticket: ticket));

    expect(tester.takeException(), isNull);
    expect(find.text('Paste the code the other phone shows.'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Save to'), findsOneWidget);
  });

  testWidgets('paste fills the code from the clipboard', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': '  blobticket123  '};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pumpTab(tester, _tab(ticket: ticket));
    await tester.tap(find.byTooltip('Paste code'));
    await tester.pumpAndSettle();

    expect(ticket.text, 'blobticket123');
    expect(find.byTooltip('Clear code'), findsOneWidget);
  });

  testWidgets('typing in the field offers a clear action', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(tester, _tab(ticket: ticket));
    expect(find.byTooltip('Paste code'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).first, 'blobabc');
    await tester.pump();

    expect(find.byTooltip('Clear code'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear code'));
    await tester.pump();
    expect(ticket.text, isEmpty);
  });

  testWidgets('a validation error is shown in the field', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(
      tester,
      _tab(ticket: ticket, error: 'Paste the share ticket you were sent.'),
    );

    expect(find.textContaining('Paste the share ticket'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an active download shows progress, speed and a cancel', (
    tester,
  ) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(tester, _tab(ticket: ticket, isReceiving: true));

    expect(find.text('Downloading files'), findsOneWidget);
    expect(find.text('35%'), findsOneWidget);
    expect(find.text('1.2 MB/s'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.textContaining('until the transfer finishes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a finished download keeps its result on screen', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);
    var receiveAnother = 0;

    await _pumpTab(
      tester,
      _tab(
        ticket: ticket,
        receiveComplete: true,
        receivedFiles: BigInt.from(3),
        receivedDestination: '/storage/emulated/0/Download/Sendme',
        onReceiveAnother: () => receiveAnother++,
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('The files are on this phone.'), findsOneWidget);
    expect(find.text('Transfer complete'), findsOneWidget);
    expect(find.text('3 files saved to'), findsOneWidget);
    expect(find.text('/storage/emulated/0/Download/Sendme'), findsOneWidget);
    expect(find.text('Download'), findsNothing);

    await tester.tap(find.text('Receive another'));
    await tester.pumpAndSettle();
    expect(receiveAnother, 1);
  });

  testWidgets('the receive actions can be activated by a screen reader', (
    tester,
  ) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);
    final semantics = tester.ensureSemantics();

    await _pumpTab(tester, _tab(ticket: ticket));

    for (final label in [
      'Change folder',
      'Paste code',
      'Storage and permissions',
    ]) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
        reason: label,
      );
    }
    semantics.dispose();
  });
}
