import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/rust/api/sendme.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';
import 'package:sendme/src/views/tabs/receive_tab.dart';
import 'package:sendme/src/widgets/common/code_plate.dart';

/// Rendered screenshots of the flows reported as broken on device: the header
/// under the status bar, the finished download and the live share plate.
/// Regenerate with `flutter test --update-goldens test/zz_visual_scratch_test.dart`.
Widget _app(Widget home) => MaterialApp(
  theme: AppTheme.light,
  builder: (context, child) => AppShell(child: child ?? const SizedBox()),
  home: home,
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  // Unmount so periodic timers (log polling) are cancelled before the test
  // finishes.
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('dashboard with a status bar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(const DashboardPage()));
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(DashboardPage),
      matchesGoldenFile('goldens/dashboard.png'),
    );
    await _settle(tester);
  });

  testWidgets('receive done', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ReceiveTab(
            ticketController: TextEditingController(),
            destController: TextEditingController(
              text: '/storage/emulated/0/Download/Sendme',
            ),
            isReceiving: false,
            receiveStatus: '',
            receiveProgress: 0,
            receiveSpeed: null,
            elapsedTime: null,
            receiveError: null,
            receiveComplete: true,
            receivedFiles: BigInt.from(2),
            receivedDestination: '/storage/emulated/0/Download/Sendme',
            onReceiveAnother: () {},
            onPickDestFolder: () {},
            onShowStorageInfo: () {},
            onStartDownloading: () {},
            onCancelDownloading: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(ReceiveTab),
      matchesGoldenFile('goldens/receive_done.png'),
    );
    await _settle(tester);
  });

  testWidgets('plate connected', (tester) async {
    tester.view.physicalSize = const Size(390, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: ShareCodePlate(
              ticket:
                  'blobacqo3alujnrmedtnaasrtvnmvmab67hpzywj247vna4l6nl2blt34ajdnb2hi4dthixs6ylqomys2mjoojswyylzfzxdaltjojxwqltmnfxgwlrpaqaddafjzsx4oaqavqyv4l6z64bqbqfiaibx27rycaesasniaaafwld7iumdhlfcii4nmznicaglnkzdce3vhf',
              peerState: SendPeerState.connected,
              onCopy: () {},
              onShare: () {},
              onQr: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(ShareCodePlate),
      matchesGoldenFile('goldens/plate.png'),
    );
    await _settle(tester);
  });
}
