import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sendme/main.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';

/// Pumps the real dashboard shell. The Rust bridge and path_provider are not
/// registered under `flutter test`; both failures are absorbed by the
/// controllers, which is exactly what this smoke test checks.
Future<void> _pumpDashboard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.darkTheme, home: const DashboardPage()),
  );
  await tester.runAsync(GoogleFonts.pendingFonts);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _dispose(WidgetTester tester) async {
  // Tears the page down so its log timer and controllers stop before the
  // framework checks for pending work.
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('the shell renders on a 360 px phone', (tester) async {
    await _pumpDashboard(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('SENDME'), findsOneWidget);
    expect(find.text('Select what you want to share'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('every section can be opened from the tab bar', (tester) async {
    await _pumpDashboard(tester);

    for (final label in ['Receive', 'Logs', 'Share']) {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // New sections request typefaces that have not been loaded yet.
      await tester.runAsync(GoogleFonts.pendingFonts);
      await tester.pump();
    }

    expect(tester.takeException(), isNull);
    expect(find.text('Select what you want to share'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('the app root boots into the dashboard', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SendmeApp());
    await tester.runAsync(GoogleFonts.pendingFonts);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('SENDME'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);

    await _dispose(tester);
  });
}
