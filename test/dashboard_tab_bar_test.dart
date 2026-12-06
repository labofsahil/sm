import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/widgets/common/dashboard_tab_bar.dart';

class _Harness extends StatefulWidget {
  const _Harness({required this.width});

  final double width;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness>
    with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        body: Column(
          children: [
            DashboardTabBar(controller: _controller),
            Expanded(
              child: TabBarView(
                controller: _controller,
                children: const [
                  Center(child: Text('share-body')),
                  Center(child: Text('receive-body')),
                  Center(child: Text('logs-body')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _pumpAt(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 640);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(_Harness(width: width));
  await _settleFonts(tester);
}

/// Google Fonts loads its typefaces asynchronously; let that finish inside
/// the real event loop so the engine's "fonts changed" frame callback does
/// not outlive the widget tree.
Future<void> _settleFonts(WidgetTester tester) async {
  await tester.runAsync(GoogleFonts.pendingFonts);
  await tester.pump();
}

void main() {
  for (final width in [320.0, 360.0, 412.0]) {
    testWidgets('three tabs fit a ${width.toInt()} px phone without overflow', (
      tester,
    ) async {
      await _pumpAt(tester, width);

      expect(tester.takeException(), isNull);
      for (final tab in dashboardTabs) {
        expect(find.text(tab.label), findsOneWidget);
      }
    });
  }

  testWidgets('tapping a tab switches the visible section', (tester) async {
    await _pumpAt(tester, 360);

    expect(find.text('share-body'), findsOneWidget);
    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();

    expect(find.text('receive-body'), findsOneWidget);
    expect(find.text('share-body'), findsNothing);
  });

  testWidgets('tabs expose a spoken label richer than the short one', (
    tester,
  ) async {
    await _pumpAt(tester, 360);

    expect(find.bySemanticsLabel(RegExp('Receive files')), findsOneWidget);
  });
}
