import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/rust/api/sendme.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';
import 'package:sendme/src/views/tabs/receive_tab.dart';
import 'package:sendme/src/widgets/common/code_plate.dart';

Widget _app(Widget home) => MaterialApp(
  theme: AppTheme.light,
  builder: (context, child) => AppShell(child: child ?? const SizedBox()),
  home: home,
);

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
      matchesGoldenFile(Uri.file('/tmp/shots/dashboard.png')),
    );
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
      matchesGoldenFile(Uri.file('/tmp/shots/receive_done.png')),
    );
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
      matchesGoldenFile(Uri.file('/tmp/shots/plate.png')),
    );
  });
}
