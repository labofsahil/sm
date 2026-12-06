import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/views/tabs/receive_tab.dart';

Widget _tab({
  required TextEditingController ticket,
  String? error,
  VoidCallback? onStart,
}) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    home: Scaffold(
      body: ReceiveTab(
        ticketController: ticket,
        destController: TextEditingController(text: '/tmp'),
        isReceiving: false,
        receiveStatus: '',
        receiveProgress: 0,
        receiveError: error,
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
  await tester.runAsync(GoogleFonts.pendingFonts);
  await tester.pump();
}

void main() {
  testWidgets('the receive form fits a 360 px phone', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(tester, _tab(ticket: ticket));

    expect(tester.takeException(), isNull);
    expect(find.text('Download Files'), findsOneWidget);
  });

  testWidgets('paste fills the ticket from the clipboard', (tester) async {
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
    await tester.tap(find.byTooltip('Paste ticket'));
    await tester.pumpAndSettle();

    expect(ticket.text, 'blobticket123');
    expect(find.byTooltip('Clear ticket'), findsOneWidget);
  });

  testWidgets('typing in the field offers a clear action', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(tester, _tab(ticket: ticket));
    expect(find.byTooltip('Paste ticket'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'blobabc');
    await tester.pump();

    expect(find.byTooltip('Clear ticket'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear ticket'));
    await tester.pump();
    expect(ticket.text, isEmpty);
  });

  testWidgets('a validation error is shown above the actions', (tester) async {
    final ticket = TextEditingController();
    addTearDown(ticket.dispose);

    await _pumpTab(
      tester,
      _tab(ticket: ticket, error: 'Paste the share ticket you were sent.'),
    );

    expect(find.textContaining('Paste the share ticket'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
