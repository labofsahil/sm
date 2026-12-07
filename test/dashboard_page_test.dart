import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/main.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';

import 'support/test_fonts.dart';

/// Pumps the real dashboard shell. The Rust bridge and path_provider are not
/// registered under `flutter test`; both failures are absorbed by the
/// controllers, which is exactly what this smoke test checks.
Future<void> _pumpDashboard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => AppShell(child: child ?? const SizedBox()),
      home: const DashboardPage(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _dispose(WidgetTester tester) async {
  // Tears the page down so its log timer and controllers stop before the
  // framework checks for pending work.
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadBundledFonts);

  testWidgets('the shell renders on a 360 px phone', (tester) async {
    await _pumpDashboard(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Sendme'), findsOneWidget);
    expect(find.text('Idle'), findsOneWidget);
    expect(find.text('Pick the file, then show the code.'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('every section can be opened from the tab bar', (tester) async {
    await _pumpDashboard(tester);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.text('Paste the code the other phone shows.'), findsOneWidget);

    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.text('LOGS'), findsOneWidget);

    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Pick the file, then show the code.'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('the header clears the system status bar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => AppShell(child: child ?? const SizedBox()),
        home: const DashboardPage(),
      ),
    );
    await tester.pump();

    expect(tester.getTopLeft(find.text('Sendme')).dy, greaterThanOrEqualTo(24));
    expect(tester.getTopLeft(find.text('Idle')).dy, greaterThanOrEqualTo(24));

    await _dispose(tester);
  });

  testWidgets('the app root boots into the dashboard', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SendmeApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Sendme'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);

    await _dispose(tester);
  });
}
