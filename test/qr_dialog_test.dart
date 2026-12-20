import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/widgets/qr_dialog.dart';

import 'support/test_fonts.dart';

void main() {
  setUpAll(loadBundledFonts);

  testWidgets('QR dialog renders realistic ticket and copies share code', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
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

    const ticket =
        'blobacqo3alujnrmedtnaasrtvnmvmab67hpzywj247vna4l6nl2blt34ajdnb2hi4dthixs6ylqomys2mjoojswyylzfzxdaltjojxwqltmnfxgwlrpaqaddafjzsx4oaqavqyv4l6z64bqbqfiaibx27rycaesasniaaafwld7iumdhlfcii4nmznicaglnkzdce3vhf';

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => AppShell(child: child ?? const SizedBox()),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: QrDialog(ticket: ticket, fileName: 'my_folder'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Scan to connect'), findsOneWidget);
    expect(find.text('Sharing · my_folder'), findsOneWidget);
    expect(find.textContaining('too long'), findsNothing);

    await tester.tap(find.text('Copy code'));
    await tester.pumpAndSettle();

    expect(copied, ticket);
  });
}
